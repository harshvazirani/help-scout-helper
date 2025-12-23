# frozen_string_literal: true

require_relative "error"

module HelpScout
  # Manages OAuth2 token lifecycle for Help Scout API
  #
  # Responsibilities:
  # - Fetching access tokens via client credentials flow
  # - Caching tokens in-memory with expiry (5-minute safety buffer)
  # - Thread-safe token access
  # - Token refresh on expiry
  #
  # Usage:
  #   manager = TokenManager.new(client_id: "...", client_secret: "...")
  #   token = manager.access_token  # fetches or returns cached token
  #   manager.invalidate!           # force refresh on next access
  class TokenManager
    TOKEN_URL = "https://api.helpscout.net/v2/oauth2/token"
    EXPIRY_BUFFER = 5.minutes  # Refresh before actual expiry

    def initialize(client_id:, client_secret:, connection_factory: nil)
      @client_id = client_id
      @client_secret = client_secret
      @connection_factory = connection_factory
      @mutex = Mutex.new
      @access_token = nil
      @token_expires_at = nil

      validate_credentials!
    end

    # Returns a valid access token, fetching a new one if needed
    # Thread-safe: uses mutex to prevent concurrent token fetches
    def access_token
      @mutex.synchronize do
        fetch_token! unless token_valid?
        @access_token
      end
    end

    # Force token refresh on next access
    def invalidate!
      @mutex.synchronize do
        @access_token = nil
        @token_expires_at = nil
      end
    end

    # Check if current token is valid (has token and not expired)
    def token_valid?
      @access_token.present? && @token_expires_at.present? && Time.current < @token_expires_at
    end

    private

    attr_reader :client_id, :client_secret

    def validate_credentials!
      raise ArgumentError, "Help Scout client_id is required" if @client_id.blank?
      raise ArgumentError, "Help Scout client_secret is required" if @client_secret.blank?
    end

    def fetch_token!
      log_info("Fetching new Help Scout access token")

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
        data = JSON.parse(response.body)
        @access_token = data["access_token"]
        # Help Scout tokens expire in ~2 days (172800 seconds)
        expires_in = data["expires_in"] || 172_800
        @token_expires_at = Time.current + expires_in.seconds - EXPIRY_BUFFER
        log_info("Access token obtained, expires in #{expires_in}s")
      else
        log_error("Failed to obtain access token: HTTP #{response.status}")
        raise UnauthorizedError.new(
          "Failed to obtain Help Scout access token: #{response.status}",
          status_code: response.status
        )
      end
    end

    def connection
      @connection ||= if @connection_factory
        @connection_factory.build_token_connection
      else
        build_default_connection
      end
    end

    def build_default_connection
      Faraday.new(url: TOKEN_URL) do |conn|
        conn.request :url_encoded
        conn.options.open_timeout = 10
        conn.options.read_timeout = 30
        conn.adapter Faraday.default_adapter
      end
    end

    def log_info(message)
      Rails.logger.info("[HelpScout::TokenManager] #{message}")
    end

    def log_error(message)
      Rails.logger.error("[HelpScout::TokenManager] #{message}")
    end
  end
end

