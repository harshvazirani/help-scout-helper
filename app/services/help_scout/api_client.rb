# frozen_string_literal: true

require "set"
require_relative "../../../lib/help_scout/error"
require_relative "token_manager"
require_relative "connection_factory"
require_relative "response_handler"

# Docs: https://developer.helpscout.com/mailbox-api/
module HelpScout
  # Focused on domain operations only. Delegates plumbing to collaborators.

  class ApiClient
    def initialize
      @connection_factory = ConnectionFactory.new
      @token_manager = TokenManager.new
      @response_handler = ResponseHandler.new
      @connection = @connection_factory.build_connection
    end

    # Handles 301 redirects for merged/moved conversations
    # @param embed [Symbol, Array<Symbol>, nil] Optional embed (e.g., :threads)
    # @return [Hash] Conversation data with optional embedded threads
    def get_conversation(conversation_id, embed: nil)
      path = "conversations/#{conversation_id}"
      path += "?embed=#{Array(embed).join(',')}" if embed.present?
      context = { conversation_id: conversation_id, operation: "get_conversation" }

      response = execute_request(:get, path)
      response = follow_redirect(response, embed: embed) if response.status == 301

      response_handler.handle(response, context: context)
    end

    # Note: This REPLACES all existing tags with the provided list.
    # On 404, attempts to resolve merged/moved conversation and retry.
    # Tags are validated and sanitized before sending.
    #
    # @param tag_names [Array<String>] Array of tag names to set (empty array removes all tags)
    # @return [Hash] Response data (empty on success)
    def update_tags(conversation_id, tag_names)
      if tag_names.nil?
        raise ArgumentError, "tag_names is required (use empty array to remove all tags)"
      end

      unless tag_names.respond_to?(:each)
        raise ArgumentError, "tag_names must be an array, got #{tag_names.class}"
      end

      sanitized_tags = sanitize_tags(tag_names)
      payload = { tags: sanitized_tags }
      context = {
        conversation_id: conversation_id,
        operation: "update_tags",
        tag_count: sanitized_tags.size
      }

      response = execute_request(:put, "conversations/#{conversation_id}/tags", payload)

      # Handle merged/moved conversations
      if response.status == 404
        resolved = resolve_moved_conversation(conversation_id)
        if resolved && resolved != conversation_id.to_s
          Rails.logger.info("[HelpScout::ApiClient] Conversation #{conversation_id} moved to #{resolved}, retrying update_tags")
          context[:resolved_conversation_id] = resolved
          response = execute_request(:put, "conversations/#{resolved}/tags", payload)
        end
      end

      response_handler.handle(response, context: context)
    end

    # @return [Hash] Response with _embedded.conversations and pagination info
    def fetch_unassigned_conversations(page: 1, per_page: 25)
      params = {
        status: "active", # TODO: Check if this should also include pending conversations.
        sortField: "createdAt",
        sortOrder: "asc" # oldest first
      }
      params[:query] = '(assigned:"Unassigned")'
      params[:page] = page if page > 1
      params[:pageSize] = per_page if per_page != 25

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

    attr_reader :token_manager, :response_handler

    def execute_request(method, path, body = nil, retry_on_401: true)
      token = token_manager.access_token

      # Note: HTTP headers use string keys (not symbols) as they are external HTTP protocol
      # metadata, not parsed JSON application data. This follows standard Ruby HTTP client
      # conventions and creates a clear separation: JSON response bodies use symbol keys,
      # while protocol-level headers/ENV use string keys.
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
        Rails.logger.info("[HelpScout::ApiClient] Received 401, refreshing token and retrying")
        token_manager.invalidate!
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
      Rails.logger.error("[HelpScout::ApiClient] #{message}: #{method.to_s.upcase} #{path}")
      error = NetworkError.new("Help Scout API #{message}", original_error: original_error)
      capture_to_sentry(error, { method: method.to_s.upcase, path: path })
      raise error
    end

    def follow_redirect(response, embed: nil)
      # HTTP headers use string keys (external protocol data, not parsed JSON)
      new_location = response.headers["Location"]
      return response unless new_location

      match = new_location.match(%r{/conversations/(\d+)})
      new_id = match[1] if match
      return response unless new_id

      Rails.logger.info("[HelpScout::ApiClient] Following redirect to conversation #{new_id}")
      path = "conversations/#{new_id}"
      path += "?embed=#{Array(embed).join(',')}" if embed.present?
      execute_request(:get, path)
    end

    def resolve_moved_conversation(conversation_id)
      response = execute_request(:get, "conversations/#{conversation_id}")

      case response.status
      when 301
        # HTTP headers use string keys (external protocol data, not parsed JSON)
        location = response.headers["Location"]
        return nil unless location

        match = location.match(%r{/conversations/(\d+)})
        match[1] if match
      when 200
        conversation_id.to_s
      end
    rescue HelpScout::Error => e
      Rails.logger.warn("[HelpScout::ApiClient] Failed to resolve moved conversation #{conversation_id}: #{e.message}")
      nil
    end

    def sanitize_tags(tags)
      seen = Set.new
      duplicates_removed = 0
      blanks_removed = 0

      result = tags.each_with_object([]) do |tag, arr|
        cleaned = tag.to_s.strip
        if cleaned.empty?
          blanks_removed += 1
          next
        end

        normalized = cleaned.downcase
        if seen.include?(normalized)
          duplicates_removed += 1
        else
          seen.add(normalized)
          arr << cleaned
        end
      end

      Rails.logger.warn("[HelpScout::ApiClient] Removed #{blanks_removed} blank tag(s)") if blanks_removed > 0
      Rails.logger.warn("[HelpScout::ApiClient] Removed #{duplicates_removed} duplicate tag(s)") if duplicates_removed > 0

      result
    end

    def capture_to_sentry(error, context)
      return unless defined?(Sentry) && Sentry.initialized?

      Sentry.capture_exception(error, extra: context.merge(
        error_class: error.class.name,
        status_code: error.respond_to?(:status_code) ? error.status_code : nil,
        log_ref: error.respond_to?(:log_ref) ? error.log_ref : nil
      ))
    end
  end
end
