# frozen_string_literal: true

module HelpScout
  # Responsibilities:
  # - Faraday connection construction
  # - Retry middleware configuration with exponential backoff
  # - Timeout configuration
  class ConnectionFactory
    include ::Logging

    BASE_URL = "https://api.helpscout.net/v2".freeze
    TIMEOUTS = { open_timeout: 10, read_timeout: 30 }
    RETRY_OPTIONS = {
      max: 2,
      interval: (ENV["RAILS_ENV"] == "test" ? 0.01 : 0.5),
      interval_randomness: 0.5,
      backoff_factor: 2, # Exponential backoff
      retry_statuses: [408, 502, 503, 504], # Note: 429 (rate limit) is intentionally NOT retried
      exceptions: [Faraday::TimeoutError, Faraday::ConnectionFailed, Faraday::RetriableResponse]
    }.freeze

    def build
      Faraday.new(url: BASE_URL) do |conn|
        conn.options.update(TIMEOUTS)
        conn.request :retry, RETRY_OPTIONS.merge(retry_block: method(:on_retry))
        conn.adapter Faraday.default_adapter
      end
    end

    private

    # Callback invoked before each retry (for observability)
    def on_retry(retry_info)
      # Extract variables directly from the hash
      retry_info => { env:, retry_count:, exception: }

      log_params = { retry_count: retry_count, method: env&.method&.to_s&.upcase, path: env&.url&.path }

      if exception
        log_message(:info, "Retry after exception", log_params.merge(exception: exception.class.name))
      elsif env&.status
        log_message(:info, "Retry after HTTP status", log_params.merge(status: env.status))
      end
    end
  end
end