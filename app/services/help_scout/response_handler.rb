# frozen_string_literal: true

require_relative "error"

module HelpScout
  # Handles HTTP response parsing and error mapping for Help Scout API
  #
  # Responsibilities:
  # - Parsing JSON response bodies
  # - Mapping HTTP status codes to error classes
  # - Extracting structured error details from Help Scout error responses
  # - Logging with safe context (no PII)
  # - Sentry error capture for critical errors
  #
  # This keeps error handling data-driven and testable.
  class ResponseHandler
    # Status code to error class mapping
    # Format: status => { class: ErrorClass, message: "default message", capture: bool }
    ERROR_MAPPING = {
      301 => { class: NotFoundError, message: "Resource moved permanently" },
      400 => { class: Error, message: "Bad request", log_level: :warn },
      401 => { class: UnauthorizedError, message: "Invalid credentials or token", log_level: :warn },
      403 => { class: AccessDeniedError, message: "Access denied", capture: true, log_level: :error },
      404 => { class: NotFoundError, message: "Resource not found" },
      409 => { class: ConflictError, message: "Conflict", log_level: :warn },
      412 => { class: PreconditionFailedError, message: "Precondition failed", log_level: :warn },
      413 => { class: Error, message: "Payload too large", log_level: :warn },
      415 => { class: Error, message: "Unsupported media type", log_level: :warn },
      423 => { class: ResourceLockedError, message: "Resource locked", log_level: :warn },
      429 => { class: :rate_limit, message: "Rate limit exceeded", log_level: :warn },
      500 => { class: ServerError, message: "Internal server error", capture: true, log_level: :error },
      503 => { class: ServerError, message: "Service unavailable", capture: true, log_level: :error },
      504 => { class: ServerError, message: "Gateway timeout (safe to retry)", log_level: :warn }
    }.freeze

    def initialize(logger: nil)
      @logger = logger || Rails.logger
    end

    # Handle a Faraday response and return parsed body or raise appropriate error
    # @param response [Faraday::Response] The HTTP response
    # @param context [Hash] Additional context for logging (conversation_id, operation)
    # @return [Hash] Parsed response body for success responses
    # @raise [HelpScout::Error] subclass for error responses
    def handle(response, context: {})
      body = parse_json(response.body)
      log_ref = body&.dig("logRef")

      return body || {} if success_status?(response.status)

      handle_error(response, body, log_ref, context)
    end

    # Parse JSON response body safely
    # @param body [String, nil] Raw response body
    # @return [Hash, nil] Parsed JSON or empty hash
    def parse_json(body)
      return {} if body.blank?

      JSON.parse(body)
    rescue JSON::ParserError => e
      log(:warn, "Failed to parse response JSON: #{e.message}")
      {}
    end

    private

    attr_reader :logger

    def success_status?(status)
      [200, 201, 204].include?(status)
    end

    def handle_error(response, body, log_ref, context)
      status = response.status
      mapping = ERROR_MAPPING[status] || ERROR_MAPPING[status_range(status)]

      if mapping
        raise_mapped_error(mapping, body, log_ref, context, response)
      else
        raise_generic_error(status, body, log_ref, context)
      end
    end

    def status_range(status)
      # For 5xx errors not explicitly mapped
      (500..599).include?(status) ? :server_error : nil
    end

    def raise_mapped_error(mapping, body, log_ref, context, response)
      # Special handling for rate limit errors
      if mapping[:class] == :rate_limit
        raise_rate_limit_error(response, log_ref, context)
        return
      end

      error_message = build_error_message(body, mapping[:message])
      log(mapping[:log_level] || :info, error_message, context)

      error = mapping[:class].new(
        "Help Scout: #{error_message}",
        status_code: response.status,
        log_ref: log_ref
      )

      capture_to_sentry(error, context) if mapping[:capture]
      raise error
    end

    def raise_rate_limit_error(response, log_ref, context)
      retry_after = response.headers["X-RateLimit-Retry-After"]&.to_i
      remaining = response.headers["X-RateLimit-Remaining-Minute"]
      log(:warn, "Rate limited. Retry after: #{retry_after}s, remaining: #{remaining}", context)

      raise RateLimitError.new(
        "Help Scout API rate limit exceeded",
        retry_after: retry_after,
        status_code: 429,
        log_ref: log_ref
      )
    end

    def raise_generic_error(status, body, log_ref, context)
      if (500..599).include?(status)
        error_message = "Server error: #{status}"
        log(:error, error_message, context)
        error = ServerError.new("Help Scout #{error_message}", status_code: status, log_ref: log_ref)
        capture_to_sentry(error, context)
        raise error
      else
        error_message = build_error_message(body, "HTTP #{status}")
        log(:warn, "Unexpected status #{status}: #{error_message}", context)
        raise Error.new("Help Scout API error: #{error_message}", status_code: status, log_ref: log_ref)
      end
    end

    # Build detailed error message from Help Scout error response
    # Help Scout returns structured errors in _embedded.errors array
    def build_error_message(body, default_message)
      return default_message unless body.is_a?(Hash)

      # Try to extract structured error details
      embedded_errors = body.dig("_embedded", "errors")
      if embedded_errors.is_a?(Array) && embedded_errors.any?
        return embedded_errors.map { |err| format_embedded_error(err) }.join("; ")
      end

      # Fallback to simple message field
      body["message"] || body["error"] || default_message
    end

    def format_embedded_error(err)
      parts = []
      parts << err["path"] if err["path"]
      parts << err["message"] if err["message"]
      parts << "(value: #{err['rejectedValue']})" if err["rejectedValue"]
      parts.join(" ")
    end

    def log(level, message, context = {})
      formatted = "[HelpScout::ResponseHandler] #{message}#{format_context(context)}"
      logger.public_send(level, formatted)
    end

    def format_context(context)
      return "" if context.empty?

      " | #{context.map { |k, v| "#{k}=#{v}" }.join(", ")}"
    end

    def capture_to_sentry(error, context)
      return unless defined?(Sentry) && Sentry.initialized?

      Sentry.capture_exception(error, extra: context.merge(
        error_class: error.class.name,
        status_code: error.status_code,
        log_ref: error.log_ref
      ))
    end
  end
end

