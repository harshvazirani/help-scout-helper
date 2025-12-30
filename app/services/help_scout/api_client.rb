# frozen_string_literal: true

require "set"
require_relative "../../../lib/help_scout/error"

# Docs: https://developer.helpscout.com/mailbox-api/
# Focused on domain operations only. Delegates plumbing to collaborators.
module HelpScout
  class ApiClient
    include ::Logging
    include ::SentryCapture

    DEFAULT_PER_PAGE = 25
    MAILBOX_ID = ENV["HELP_SCOUT_MAILBOX_ID"]

    def initialize
      @token_manager = TokenManager.new
      @response_handler = ResponseHandler.new
      @connection = ConnectionFactory.new.build
    end

    # Handles 301 redirects for merged/moved conversations
    def get_conversation(conversation_id, embed: nil)
      path = "conversations/#{conversation_id}"
      path += "?embed=#{embed}" if embed.present?

      response = execute_request(:get, path)

      if response.status == 301
        new_id = response.headers["Location"].split("/").last
        log_message(:info, "Following redirect to conversation #{new_id}")
        return get_conversation(new_id, embed:) if new_id
      end

      response_handler.handle(response, context: { conversation_id:, operation: __method__ })
    end

    # Note: This REPLACES all existing tags with the provided list.
    # Note: We intentionally do NOT retry on 404 for merged/moved conversations.
    def update_tags(conversation_id, tags)
      sanitized_tags = Array(tags)
                         .map { |t| t.to_s.squish }
                         .select(&:present?)
                         .uniq(&:downcase)

      response = execute_request(:put, "conversations/#{conversation_id}/tags", { tags: sanitized_tags })
      response_handler.handle(response, context: { conversation_id:, operation: __method__, tags: Array(tags).join(", ") })
    end

    # @return [Hash] Response with _embedded.conversations and pagination info
    def fetch_unassigned_conversations(page: 1, per_page: DEFAULT_PER_PAGE)
      params = {
        status: "all", # get all statuses including closed; clarified with Darby
        sortField: "createdAt",
        sortOrder: "asc", # oldest first
        query: '(assigned:"Unassigned")',
        mailbox: MAILBOX_ID.presence,
        page: page > 1 ? page : nil,
        pageSize: per_page != DEFAULT_PER_PAGE ? per_page : nil
      }.compact

      response = execute_request(:get, "conversations?#{params.to_query}")
      response_handler.handle(response, context: { operation: __method__, page: })
    end

    def get_customer(customer_id)
      response = execute_request(:get, "customers/#{customer_id}")
      response_handler.handle(response, context: { customer_id:, operation: __method__ })
    end

    private

    attr_reader :token_manager, :response_handler

    def execute_request(method, path, body = nil, retry_on_401: true)
      response = @connection.public_send(method, path) do |req|
        req.headers["Authorization"] = "Bearer #{token_manager.access_token}"
        req.headers["Accept"] = "application/json"
        if body
          req.headers["Content-Type"] = "application/json"
          req.body = body.to_json
        end
      end

      # Auto-retry once on 401 (token may have been revoked externally)
      if response.status == 401 && retry_on_401
        log_message(:info, "Received 401, refreshing token and retrying")
        token_manager.invalidate!
        return execute_request(method, path, body, retry_on_401: false)
      end

      response
    rescue Faraday::TimeoutError => e
      raise_network_error("request timed out", e, method, path)
    rescue Faraday::Error => e
      raise_network_error("network error: #{e.message}", e, method, path)
    end

    def raise_network_error(message, original_error, method, path)
      log_message(:error, "#{message}: #{method.to_s.upcase} #{path}")
      error = NetworkError.new("Help Scout API #{message}", original_error:)
      capture_exception(error, { method: method.to_s.upcase, path: path })
      raise error
    end
  end
end
