# frozen_string_literal: true

require_relative "../../../lib/help_scout/error"

module HelpScout
  # Responsibilities:
  # - Fetching access tokens via client credentials flow
  # - Caching tokens in-memory with expiry (5-minute safety buffer)
  # - Thread-safe token access
  # - Token refresh on expiry
  class TokenManager
    include ::Logging

    TOKEN_URL = "https://api.helpscout.net/v2/oauth2/token"
    DEFAULT_EXPIRY = 172_800
    EXPIRY_BUFFER = 5.minutes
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
      @access_token = nil
      @token_expires_at = nil

      raise ArgumentError, "Help Scout client_id is required" if @client_id.blank?
      raise ArgumentError, "Help Scout client_secret is required" if @client_secret.blank?
    end

    def access_token
      @mutex.synchronize do
        # If token is present and fresh, return it immediately
        return @access_token if @access_token && @token_expires_at && Time.current < @token_expires_at

        log_message(:info, "Fetching new Help Scout access token")

        begin
          response = connection.post("/v2/oauth2/token") do |req|
            req.body = {
              grant_type: "client_credentials",
              client_id: @client_id,
              client_secret: @client_secret
            }
          end

          if response.status == 200
            data = JSON.parse(response.body, symbolize_names: true)
                       .deep_transform_keys { |key| key.to_s.underscore.to_sym }

            @access_token = data[:access_token]
            expires_in = data[:expires_in] || DEFAULT_EXPIRY
            @token_expires_at = Time.current + expires_in.seconds - EXPIRY_BUFFER

            log_message(:info, "Access token obtained, expires in #{expires_in}s")
          else
            log_message(:error, "Help Scout Auth Failed: HTTP #{response.status}")
            raise UnauthorizedError.new("Auth failed: #{response.status}", status_code: response.status)
          end
        rescue Faraday::Error => e
          raise NetworkError.new("Token request failed: #{e.message}", original_error: e)
        rescue JSON::ParserError => e
          raise Error.new("Failed to parse Help Scout response: #{e.message}")
        end

        @access_token
      end
    end

    def invalidate!
      @mutex.synchronize do
        @access_token = nil
        @token_expires_at = nil
      end
    end

    private

    def connection
      @connection ||= Faraday.new(url: TOKEN_URL) do |conn|
        conn.request :url_encoded
        conn.options.update(TIMEOUTS)
        # Uses a lambda to maintain 'self' context for the private method call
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