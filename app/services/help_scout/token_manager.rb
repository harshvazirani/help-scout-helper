# frozen_string_literal: true

require_relative "../../../lib/help_scout/error"

module HelpScout
  # Responsibilities:
  # - Fetching access tokens via client credentials flow
  # - Caching tokens in-memory with expiry (5-minute safety buffer)
  # - Thread-safe token access
  # - Token refresh on expiry
  class TokenManager
    TOKEN_URL = "https://api.helpscout.net/v2/oauth2/token"
    EXPIRY_BUFFER = 5.minutes  # Refresh before actual expiry
    OPEN_TIMEOUT = 10
    READ_TIMEOUT = 30
    DEFAULT_EXPIRY = 172_800 # Help Scout tokens expire in ~2 days (172800 seconds)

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
        unless @access_token.present? && @token_expires_at.present? && Time.current < @token_expires_at
          fetch_token!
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

    attr_reader :client_id, :client_secret

    def fetch_token!
      Rails.logger.info("[HelpScout::TokenManager] Fetching new Help Scout access token")

      response = connection.post("/v2/oauth2/token") do |req|
        req.body = {
          grant_type: "client_credentials",
          client_id: client_id,
          client_secret: client_secret
        }
      end

      handle_token_response(response)
    rescue Faraday::TimeoutError => e
      raise NetworkError.new("Token request timed out", original_error: e)
    rescue Faraday::ConnectionFailed => e
      raise NetworkError.new("Token request connection failed: #{e.message}", original_error: e)
    rescue JSON::ParserError => e
      raise Error.new("Failed to parse token response: #{e.message}")
    end

    def handle_token_response(response)
      if response.status == 200
        data = JSON.parse(response.body, symbolize_names: true)
        @access_token = data[:access_token]
        expires_in = data[:expires_in] || DEFAULT_EXPIRY
        @token_expires_at = Time.current + expires_in.seconds - EXPIRY_BUFFER
        message = "Access token obtained, expires in #{expires_in}s"
        Rails.logger.info("[HelpScout::TokenManager] #{message}")
      else
        message = "Failed to obtain access token: HTTP #{response.status}"
        Rails.logger.error("[HelpScout::TokenManager] #{message}")
        raise UnauthorizedError.new(
          "Failed to obtain Help Scout access token: #{response.status}",
          status_code: response.status
        )
      end
    end

    def connection
      @connection ||= Faraday.new(url: TOKEN_URL) do |conn|
        conn.request :url_encoded
        conn.options.open_timeout = OPEN_TIMEOUT
        conn.options.read_timeout = READ_TIMEOUT
        conn.adapter Faraday.default_adapter
      end
    end
  end
end

