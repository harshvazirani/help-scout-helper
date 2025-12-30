# frozen_string_literal: true

require_relative "../../../lib/help_scout/error"

module HelpScout
  class ResponseHandler
    include ::Logging
    include ::Parsing
    include ::SentryCapture

    HEADERS = {
      retry_after: "X-RateLimit-Retry-After",
      remaining: "X-RateLimit-Remaining-Minute"
    }.freeze

    SUCCESS_STATUSES = [200, 201, 204].freeze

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
      429 => { class: RateLimitError, message: "Rate limit exceeded", log_level: :warn },
      500 => { class: ServerError, message: "Internal server error", capture: true, log_level: :error },
      503 => { class: ServerError, message: "Service unavailable", capture: true, log_level: :error },
      504 => { class: ServerError, message: "Gateway timeout (safe to retry)", log_level: :warn }
    }.freeze

    def handle(response, context: {})
      body = parse_body(response.body)
      return body if response.status.in?(SUCCESS_STATUSES)

      handle_rate_limit!(response, body, context) if response.status == 429

      mapping = ERROR_MAPPING.fetch(response.status) do
        raise Error.new("Unexpected status #{response.status}",
                        status_code: response.status, log_ref: body[:log_ref])
      end

      raise_mapped_error(mapping, response.status, body, context)
    end

    private

    # This ensures plain text error pages don't prevent proper error handling
    # we still raise the appropriate error based on status code.
    def parse_body(raw_body)
      return {} if raw_body.blank?

      standardize_json(raw_body)
    rescue JSON::ParserError => e
      log_message(:warn, "Failed to parse response JSON: #{e.message}")
      {}
    end

    def handle_rate_limit!(response, body, context)
      retry_after = response.headers[HEADERS[:retry_after]]&.to_i
      remaining = response.headers[HEADERS[:remaining]]

      message = "Rate limited. Retry after: #{retry_after}s, remaining: #{remaining}"
      log_message(:warn, message, context)

      raise RateLimitError.new(
        "Help Scout API rate limit exceeded",
        retry_after: retry_after,
        status_code: 429,
        log_ref: body[:log_ref]
      )
    end

    def raise_mapped_error(mapping, status, body, context)
      error_message = build_error_message(body, mapping[:message])
      log_message(mapping[:log_level], error_message, context) if mapping[:log_level]

      error = mapping[:class].new("Help Scout: #{error_message}", status_code: status, log_ref: body[:log_ref])
      capture_exception(error, context) if mapping[:capture]
      raise error
    end

    # Help Scout can return structured error responses with an _embedded.errors array or simple errors
    def build_error_message(body, default)
      errors = body.dig(:_embedded, :errors)

      if errors.is_a?(Array)
        errors.map { |e| format_error_item(e) }.join("; ")
      else
        body[:message] || body[:error] || default
      end
    end

    def format_error_item(error)
      [
        error[:path],
        error[:message],
        error[:rejected_value] ? "(value: #{error[:rejected_value]})" : nil
      ].compact.join(" ")
    end
  end
end
