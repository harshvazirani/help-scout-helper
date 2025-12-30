# frozen_string_literal: true

require_relative "../../../lib/help_scout/error"

module HelpScout
  # Responsibilities:
  # - Fetching access tokens via client credentials flow
  # - Caching tokens in Redis for cross-process sharing
  # - Thread-safe token access within a process
  # - Token refresh on expiry
  class TokenManager
    include ::Logging
    include ::Parsing

    TOKEN_URL = "https://api.helpscout.net/v2/oauth2/token"
    REDIS_TOKEN_KEY = "helpscout:access_token"
    DEFAULT_EXPIRY = 172_800
    # Buffer before token actually expires to avoid edge-case failures
    EXPIRY_BUFFER_SECONDS = 300
    TIMEOUTS = { open_timeout: 25, read_timeout: 45 }.freeze
    RETRY_OPTIONS = {
      max: 5,
      interval: (ENV["RAILS_ENV"] == "test" ? 0.01 : 2.0),
      interval_randomness: 0.5,
      backoff_factor: 2,
      exceptions: [Faraday::TimeoutError, Faraday::ConnectionFailed]
    }.freeze

    def initialize
      @client_id = ENV["HELPSCOUT_APP_ID"]
      @client_secret = ENV["HELPSCOUT_APP_SECRET"]
      @mutex = Mutex.new

      raise ArgumentError, "Help Scout client_id is required" if @client_id.blank?
      raise ArgumentError, "Help Scout client_secret is required" if @client_secret.blank?
    end

    def access_token
      @mutex.synchronize do
        cached = redis.get(REDIS_TOKEN_KEY)
        return cached if cached.present?

        fetch_and_cache_token!
      end
    end

    def invalidate!
      @mutex.synchronize do
        redis.del(REDIS_TOKEN_KEY)
      end
    end

    private

    def redis
      @redis ||= Redis.new(url: Rails.configuration.x.redis.url)
    end

    def fetch_and_cache_token!
      response = connection.post("/v2/oauth2/token") do |req|
        req.body = {
          grant_type: "client_credentials",
          client_id: @client_id,
          client_secret: @client_secret
        }
      end

      unless response.status == 200
        log_message(:error, "Help Scout Auth Failed: HTTP #{response.status}")
        raise UnauthorizedError.new("Auth failed: #{response.status}", status_code: response.status)
      end

      data = standardize_json(response.body)
      token = data[:access_token]
      expires_in = data[:expires_in] || DEFAULT_EXPIRY
      ttl = [expires_in - EXPIRY_BUFFER_SECONDS, 60].max

      redis.setex(REDIS_TOKEN_KEY, ttl, token)
      token
    rescue Faraday::Error => e
      raise NetworkError.new("Token request failed: #{e.message}", original_error: e)
    rescue JSON::ParserError => e
      raise Error.new("Failed to parse Help Scout response: #{e.message}")
    end

    def connection
      @connection ||= Faraday.new(url: TOKEN_URL) do |conn|
        conn.request :url_encoded
        conn.options.update(TIMEOUTS)
        conn.request :retry, RETRY_OPTIONS.merge(retry_block: method(:on_retry))
        conn.adapter Faraday.default_adapter
      end
    end

    def on_retry(retry_info)
      retry_info => { retry_count:, exception: }
      log_message(:warn, "Retrying Help Scout token fetch",
                  { count: retry_count, exception: exception&.class&.name })
    end
  end
end
