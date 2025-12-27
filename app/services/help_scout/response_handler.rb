# frozen_string_literal: true

require_relative "../../../lib/help_scout/error"

module HelpScout
  # Responsibilities:
  # - Parsing JSON response bodies with symbolized keys
  # - Mapping HTTP status codes to error classes
  # - Extracting structured error details from Help Scout error responses
  # - Logging with safe context (no PII)
  # - Sentry error capture for critical errors
  class ResponseHandler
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

    # @param context [Hash] Additional context for logging (conversation_id, operation)
    # @return [Hash] Parsed response body with symbolized keys for success responses
    # @raise [HelpScout::Error] subclass for error responses
    def handle(response, context: {})
      body = parse_body(response.body)
      log_ref = body.dig(:logRef)

      return body if [200, 201, 204].include?(response.status)

      mapping = ERROR_MAPPING[response.status]

      # Handle rate limit errors specially (need to extract headers)
      if mapping && mapping[:class] == :rate_limit
        retry_after = response.headers["X-RateLimit-Retry-After"]&.to_i
        remaining = response.headers["X-RateLimit-Remaining-Minute"]

        context_str = context.empty? ? "" : " | #{context.map { |k, v| "#{k}=#{v}" }.join(", ")}"
        Rails.logger.warn("[HelpScout::ResponseHandler] Rate limited. Retry after: #{retry_after}s, remaining: #{remaining}#{context_str}")

        raise RateLimitError.new(
          "Help Scout API rate limit exceeded",
          retry_after: retry_after,
          status_code: 429,
          log_ref: log_ref
        )
      end

      # Handle mapped errors
      if mapping
        error_message = build_error_message(body, mapping[:message])
        log_level = mapping[:log_level] || :info
        context_str = context.empty? ? "" : " | #{context.map { |k, v| "#{k}=#{v}" }.join(", ")}"
        Rails.logger.public_send(log_level, "[HelpScout::ResponseHandler] #{error_message}#{context_str}")

        error = mapping[:class].new(
          "Help Scout: #{error_message}",
          status_code: response.status,
          log_ref: log_ref
        )

        capture_to_sentry(error, context) if mapping[:capture]
        raise error
      end

      # Handle unmapped errors
      if (500..599).include?(response.status)
        error_message = "Server error: #{response.status}"
        context_str = context.empty? ? "" : " | #{context.map { |k, v| "#{k}=#{v}" }.join(", ")}"
        Rails.logger.error("[HelpScout::ResponseHandler] #{error_message}#{context_str}")

        error = ServerError.new("Help Scout #{error_message}", status_code: response.status, log_ref: log_ref)
        capture_to_sentry(error, context)
        raise error
      else
        error_message = build_error_message(body, "HTTP #{response.status}")
        context_str = context.empty? ? "" : " | #{context.map { |k, v| "#{k}=#{v}" }.join(", ")}"
        Rails.logger.warn("[HelpScout::ResponseHandler] Unexpected status #{response.status}: #{error_message}#{context_str}")

        raise Error.new("Help Scout API error: #{error_message}", status_code: response.status, log_ref: log_ref)
      end
    end

    private

    def parse_body(body)
      return {} if body.blank?

      begin
        JSON.parse(body, symbolize_names: true)
      rescue JSON::ParserError => e
        Rails.logger.warn("[HelpScout::ResponseHandler] Failed to parse response JSON: #{e.message}")
        {}
      end
    end

    # Build detailed error message from Help Scout error response
    # Help Scout returns structured errors in _embedded.errors array
    def build_error_message(body, default_message)
      # Extract structured error details from _embedded.errors
      embedded_errors = body.dig(:_embedded, :errors)
      if embedded_errors.is_a?(Array) && embedded_errors.any?
        return embedded_errors.map do |err|
          [err[:path], err[:message], err[:rejectedValue] && "(value: #{err[:rejectedValue]})"]
            .compact.join(" ")
        end.join("; ")
      end

      # Fallback to simple message field
      body[:message] || body[:error] || default_message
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