# frozen_string_literal: true

module HelpScout
  # Responsibilities:
  # - Faraday connection construction
  # - Retry middleware configuration with exponential backoff
  # - Timeout configuration
  class ConnectionFactory
    BASE_URL = "https://api.helpscout.net/v2"

    # Note: 429 (rate limit) is intentionally NOT retried at the connection level.
    # RateLimitError surfaces immediately so callers can reschedule work appropriately
    # (e.g., retry_job wait: retry_after.seconds) without blocking workers.
    OPEN_TIMEOUT = 10
    READ_TIMEOUT = 30
    MAX_RETRIES = 2
    # Use 10ms interval in tests to keep test suite fast
    RETRY_INTERVAL = (ENV["RAILS_ENV"] == "test" ? 0.01 : 0.5)
    RETRY_STATUSES = [408, 502, 503, 504].freeze

    # Build a connection for API requests (JSON, with auth header)
    def build_api_connection
      Faraday.new(url: BASE_URL) do |conn|
        conn.options.open_timeout = OPEN_TIMEOUT
        conn.options.read_timeout = READ_TIMEOUT
        conn.request :retry, retry_options
        conn.adapter Faraday.default_adapter
      end
    end

    # Build a connection for token requests (form-encoded, no auth)
    def build_token_connection
      Faraday.new(url: BASE_URL) do |conn|
        conn.request :url_encoded
        conn.options.open_timeout = OPEN_TIMEOUT
        conn.options.read_timeout = READ_TIMEOUT
        conn.request :retry, retry_options
        conn.adapter Faraday.default_adapter
      end
    end

    private

    def retry_options
      {
        max: MAX_RETRIES,
        interval: RETRY_INTERVAL,
        interval_randomness: 0.5,  # Jitter to prevent thundering herd
        backoff_factor: 2,         # Exponential backoff
        retry_statuses: RETRY_STATUSES,
        exceptions: retryable_exceptions,
        retry_block: method(:on_retry)
      }
    end

    def retryable_exceptions
      [
        Faraday::TimeoutError,
        Faraday::ConnectionFailed,
        Faraday::RetriableResponse
      ]
    end

    # Callback invoked before each retry (for observability)
    def on_retry(retry_info)
      log_retry(retry_info[:env], retry_info[:retry_count], retry_info[:exception])
    end

    def log_retry(env, retry_count, exception)
      status = env&.status
      method = env&.method&.to_s&.upcase
      path = env&.url&.path

      if exception
        message = "Retry #{retry_count} after #{exception.class}: #{method} #{path}"
        Rails.logger.info("[HelpScout::ConnectionFactory] #{message}")
      elsif status
        message = "Retry #{retry_count} after HTTP #{status}: #{method} #{path}"
        Rails.logger.info("[HelpScout::ConnectionFactory] #{message}")
      end
    end
  end
end

