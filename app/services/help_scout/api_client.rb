# frozen_string_literal: true

require "set"
require_relative "../../../lib/help_scout/error"

# Docs: https://developer.helpscout.com/mailbox-api/
# Focused on domain operations only. Delegates plumbing to collaborators.
module HelpScout
  class ApiClient
    include ::Logging
    include ::SentryCapture

    def self.token_manager
      @token_manager ||= TokenManager.new
    end

    def initialize
      @response_handler = ResponseHandler.new
      @connection = ConnectionFactory.new.build
    end

    # Handles 301 redirects for merged/moved conversations
    # @param embed [Symbol, nil] Optional embed (e.g., :threads)
    # @return [Hash] Conversation data with optional embedded threads
    def get_conversation(conversation_id, embed: nil)
      path = "conversations/#{conversation_id}"
      path += "?embed=#{embed}" if embed.present?
      context = { conversation_id: conversation_id, operation: "get_conversation" }

      response = execute_request(:get, path)
      response = follow_redirect(response, embed: embed) if response.status == 301
      response_handler.handle(response, context: context)
    end

    # Note: This REPLACES all existing tags with the provided list.
    # Note: We intentionally do NOT retry on 404 for merged/moved conversations.
    #
    # @param tag_names [Array<String>] Array of tag names to set (empty array removes all tags)
    # @return [Hash] Response data (empty on success)
    def update_tags(conversation_id, tag_names)
      raise ArgumentError, "tag_names is required (use empty array to remove all tags)" if tag_names.nil?
      raise ArgumentError, "tag_names must be an array, got #{tag_names.class}" unless tag_names.respond_to?(:each)

      sanitized_tags = tag_names.map { |t| t.to_s.strip }.reject(&:empty?).uniq(&:downcase)
      context = { conversation_id: conversation_id, operation: "update_tags", tag_count: sanitized_tags.size }

      response = execute_request(:put, "conversations/#{conversation_id}/tags", { tags: sanitized_tags })
      response_handler.handle(response, context: context)
    end

    # @return [Hash] Response with _embedded.conversations and pagination info
    def fetch_unassigned_conversations(page: 1, per_page: 25)
      params = {
        status: "all", # get all statuses including closed; clarified with Darby
        sortField: "createdAt",
        sortOrder: "asc", # oldest first
        query: '(assigned:"Unassigned")',
        mailbox: ENV["HELP_SCOUT_MAILBOX_ID"].presence,
        page: page > 1 ? page : nil,
        pageSize: per_page != 25 ? per_page : nil
      }.compact

      path = "conversations?#{URI.encode_www_form(params)}"
      context = { operation: "fetch_unassigned_conversations", page: page }

      response = execute_request(:get, path)
      response_handler.handle(response, context: context)
    end

    def get_customer(customer_id)
      context = { customer_id: customer_id, operation: "get_customer" }
      response = execute_request(:get, "customers/#{customer_id}")
      response_handler.handle(response, context: context)
    end

    private

    attr_reader :response_handler

    def execute_request(method, path, body = nil, retry_on_401: true)
      token = self.class.token_manager.access_token

      # HTTP headers use string keys (external protocol data, not parsed JSON)
      response = @connection.public_send(method, path) do |req|
        req.headers["Authorization"] = "Bearer #{token}"
        req.headers["Accept"] = "application/json"
        if body
          req.headers["Content-Type"] = "application/json"
          req.body = body.to_json
        end
      end

      # Auto-retry once on 401 (token may have been revoked externally)
      if response.status == 401 && retry_on_401
        log_message(:info, "Received 401, refreshing token and retrying")
        self.class.token_manager.invalidate!
        return execute_request(method, path, body, retry_on_401: false)
      end

      response
    rescue Faraday::TimeoutError => e
      raise_network_error("request timed out", e, method, path)
    rescue Faraday::ConnectionFailed => e
      raise_network_error("connection failed: #{e.message}", e, method, path)
    rescue Faraday::Error => e
      raise_network_error("network error: #{e.message}", e, method, path)
    end

    def raise_network_error(message, original_error, method, path)
      log_message(:error, "#{message}: #{method.to_s.upcase} #{path}")
      error = NetworkError.new("Help Scout API #{message}", original_error: original_error)
      capture_exception(error, { method: method.to_s.upcase, path: path })
      raise error
    end

    def follow_redirect(response, embed: nil)
      # HTTP headers use string keys (external protocol data, not parsed JSON)
      new_location = response.headers["Location"]
      return response unless new_location

      match = new_location.match(%r{/conversations/(\d+)})
      new_id = match[1] if match
      return response unless new_id

      log_message(:info, "Following redirect to conversation #{new_id}")
      path = "conversations/#{new_id}"
      path += "?embed=#{embed}" if embed.present?
      execute_request(:get, path)
    end
  end
end
