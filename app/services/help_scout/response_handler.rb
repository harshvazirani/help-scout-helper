# frozen_string_literal: true

require_relative "../../../lib/help_scout/error"

module HelpScout
  class ResponseHandler
    include ::Logging
    include ::SentryCapture

    RETRY_AFTER_HEADER = "X-RateLimit-Retry-After".freeze
    REMAINING_MINUTE_HEADER = "X-RateLimit-Remaining-Minute".freeze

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

      case response.status
      when 200, 201, 204
        body
      when 429
        retry_after = response.headers[RETRY_AFTER_HEADER]&.to_i
        remaining = response.headers[REMAINING_MINUTE_HEADER]
        log_message(:warn, "Rate limited. Retry after: #{retry_after}s, remaining: #{remaining}", context)

        raise RateLimitError.new("Help Scout API rate limit exceeded",
                                 retry_after: retry_after, status_code: 429, log_ref: body[:log_ref])
      else
        mapping = ERROR_MAPPING[response.status]
        unless mapping.present?
          raise Error.new("Unexpected status #{response.status}", status_code: response.status, log_ref: body[:log_ref])
        end

        error_message = build_error_message(body, mapping[:message])
        log_message(mapping[:log_level], error_message, context) if mapping[:log_level]

        error = mapping[:class].new("Help Scout: #{error_message}", status_code: response.status, log_ref: body[:log_ref])
        capture_exception(error, context) if mapping[:capture]
        raise error
      end
    end

    private

    def parse_body(body)
      return {} if body.to_s.strip.empty?

      JSON.parse(body, symbolize_names: true)
          .deep_transform_keys { |k| k.to_s.underscore.to_sym }
    rescue JSON::ParserError => e
      log_message(:warn, "Failed to parse response JSON: #{e.message}")
      {}
    end

    # Help Scout can return structured error responses with an _embedded.errors array or simple errors
    def build_error_message(body, default)
      if (errors = body.dig(:_embedded, :errors)).is_a?(Array)
        errors.map { |e| [e[:path], e[:message], e[:rejected_value] && "(value: #{e[:rejected_value]})"].compact.join(" ") }.join("; ")
      else
        body[:message] || body[:error] || default
      end
    end
  end
end