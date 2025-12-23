# frozen_string_literal: true

module HelpScout
  # Builds configured Faraday connections for Help Scout API
  #
  # Responsibilities:
  # - Faraday connection construction
  # - Retry middleware configuration with exponential backoff
  # - Timeout configuration
  # - Logging middleware (optional)
  #
  # This isolates all Faraday internals from the ApiClient, making
  # retry/timeout logic reusable and testable.
  class ConnectionFactory
    BASE_URL = "https://api.helpscout.net/v2"

    # Default configurations
    # Note: 429 (rate limit) is intentionally NOT retried at the connection level.
    # RateLimitError surfaces immediately so callers can reschedule work appropriately
    # (e.g., retry_job wait: retry_after.seconds) without blocking workers.
    DEFAULTS = {
      open_timeout: 10,
      read_timeout: 30,
      max_retries: 2,
      retry_interval: 0.5,
      retry_statuses: [408, 502, 503, 504].freeze
    }.freeze

    def initialize(
      open_timeout: nil,
      read_timeout: nil,
      max_retries: nil,
      retry_interval: nil,
      logger: nil
    )
      @open_timeout = open_timeout || DEFAULTS[:open_timeout]
      @read_timeout = read_timeout || DEFAULTS[:read_timeout]
      @max_retries = max_retries || DEFAULTS[:max_retries]
      @retry_interval = retry_interval || DEFAULTS[:retry_interval]
      @logger = logger
    end

    # Build a connection for API requests (JSON, with auth header)
    def build_api_connection
      Faraday.new(url: BASE_URL) do |conn|
        configure_timeouts(conn)
        configure_retry(conn)
        conn.adapter Faraday.default_adapter
      end
    end

    # Build a connection for token requests (form-encoded, no auth)
    def build_token_connection
      Faraday.new(url: BASE_URL) do |conn|
        conn.request :url_encoded
        configure_timeouts(conn)
        configure_retry(conn)
        conn.adapter Faraday.default_adapter
      end
    end

    private

    attr_reader :open_timeout, :read_timeout, :max_retries, :retry_interval, :logger

    def configure_timeouts(conn)
      conn.options.open_timeout = open_timeout
      conn.options.read_timeout = read_timeout
    end

    def configure_retry(conn)
      conn.request :retry, retry_options
    end

    def retry_options
      {
        max: max_retries,
        interval: retry_interval,
        interval_randomness: 0.5,  # Jitter to prevent thundering herd
        backoff_factor: 2,         # Exponential backoff
        retry_statuses: DEFAULTS[:retry_statuses],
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
        log_info("Retry #{retry_count} after #{exception.class}: #{method} #{path}")
      elsif status
        log_info("Retry #{retry_count} after HTTP #{status}: #{method} #{path}")
      end
    end

    def log_info(message)
      if logger
        logger.info("[HelpScout::ConnectionFactory] #{message}")
      else
        Rails.logger.info("[HelpScout::ConnectionFactory] #{message}")
      end
    end
  end
end

