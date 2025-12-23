# frozen_string_literal: true

require "set"
require_relative "error"
require_relative "token_manager"
require_relative "connection_factory"
require_relative "response_handler"

module HelpScout
  # Help Scout API v2 client
  #
  # Focused on domain operations only:
  # - Fetching conversations and threads
  # - Managing tags (list, update)
  #
  # Delegates plumbing to collaborators:
  # - TokenManager: OAuth2 token lifecycle
  # - ConnectionFactory: Faraday connection wiring
  # - ResponseHandler: HTTP response parsing and error mapping
  #
  # See: https://developer.helpscout.com/mailbox-api/
  class ApiClient
    # Re-export error classes for backward compatibility
    Error = HelpScout::Error
    NotFoundError = HelpScout::NotFoundError
    UnauthorizedError = HelpScout::UnauthorizedError
    AccessDeniedError = HelpScout::AccessDeniedError
    ConflictError = HelpScout::ConflictError
    PreconditionFailedError = HelpScout::PreconditionFailedError
    ResourceLockedError = HelpScout::ResourceLockedError
    ServerError = HelpScout::ServerError
    RateLimitError = HelpScout::RateLimitError
    NetworkError = HelpScout::NetworkError

    def initialize(
      client_id: nil,
      client_secret: nil,
      open_timeout: nil,
      read_timeout: nil,
      max_retries: nil,
      retry_interval: nil,
      # Injectable collaborators for testing
      token_manager: nil,
      connection_factory: nil,
      response_handler: nil
    )
      resolved_client_id = client_id.presence || ENV["HELPSCOUT_APP_ID"]
      resolved_client_secret = client_secret.presence || ENV["HELPSCOUT_APP_SECRET"]

      @connection_factory = connection_factory || ConnectionFactory.new(
        open_timeout: open_timeout,
        read_timeout: read_timeout,
        max_retries: max_retries,
        retry_interval: retry_interval
      )

      @token_manager = token_manager || TokenManager.new(
        client_id: resolved_client_id,
        client_secret: resolved_client_secret,
        connection_factory: @connection_factory
      )

      @response_handler = response_handler || ResponseHandler.new
      @connection = nil
    end

    # =========================================================================
    # Domain Operations
    # =========================================================================

    # Fetch a conversation by ID with optional embedded data
    # Handles 301 redirects for merged/moved conversations
    # @param conversation_id [String, Integer] The conversation ID
    # @param embed [Symbol, Array<Symbol>, nil] Optional embed (e.g., :threads)
    # @return [Hash] Conversation data with optional embedded threads
    def get_conversation(conversation_id, embed: nil)
      path = build_conversation_path(conversation_id, embed: embed)
      context = { conversation_id: conversation_id, operation: "get_conversation" }

      response = execute_request(:get, path)
      response = follow_redirect(response, embed: embed) if response.status == 301

      response_handler.handle(response, context: context)
    end

    # Fetch conversation threads (messages)
    #
    # Per Help Scout docs, the List Threads endpoint returns 404 for merged
    # conversations: "This request will return a HTTP 404 Not Found in such case.
    # If you suspect the conversation you are trying to change was merged, call
    # the Get Conversation endpoint to get a new conversation location."
    #
    # We automatically resolve merged conversations and retry with the new ID.
    #
    # @param conversation_id [String, Integer] The conversation ID
    # @return [Hash] Response with embedded threads
    def fetch_conversation_threads(conversation_id)
      context = { conversation_id: conversation_id, operation: "fetch_threads" }
      response = execute_request(:get, "conversations/#{conversation_id}/threads")

      # Handle merged/moved conversations (returns 404, resolved via GET conversation)
      if response.status == 404
        resolved = resolve_moved_conversation(conversation_id)
        if resolved && resolved != conversation_id.to_s
          log_info("Conversation #{conversation_id} moved to #{resolved}, retrying fetch_threads")
          context[:resolved_conversation_id] = resolved
          response = execute_request(:get, "conversations/#{resolved}/threads")
        end
      end

      response_handler.handle(response, context: context)
    end

    # Get current tags for a conversation
    #
    # Extracts tags from the conversation object itself since there's no
    # documented GET /v2/conversations/{id}/tags endpoint.
    #
    # Merged conversations are handled automatically: GET /conversations/{id}
    # returns 301 with Location header for 60 days post-merge, which we follow
    # to retrieve the merged conversation's tags.
    #
    # @param conversation_id [String, Integer] The conversation ID
    # @return [Array<String>] Array of tag names
    # @raise [NotFoundError] if conversation doesn't exist or was merged > 60 days ago
    def list_tags(conversation_id)
      conversation = get_conversation(conversation_id)
      extract_tags_from_conversation(conversation)
    end

    # Extract tag names from a conversation response
    #
    # Per Help Scout API docs, conversation tags are returned as:
    #   "tags": [{ "id": 123, "color": "#...", "tag": "tag-name" }]
    #
    # Note: The "tag" field contains the name, NOT "name" (which is used
    # in the account-level GET /v2/tags endpoint response).
    #
    # @param conversation [Hash] Conversation data from Help Scout API
    # @return [Array<String>] Array of tag names
    def extract_tags_from_conversation(conversation)
      tags = conversation["tags"] || []
      tags.map { |t| t["tag"] || t["name"] }.compact
    end

    # Update tags for a conversation
    #
    # Note: This REPLACES all existing tags with the provided list.
    # On 404, attempts to resolve merged/moved conversation and retry.
    #
    # Tags are validated and sanitized before sending:
    # - Raises ArgumentError if tag_names is nil (must be an array)
    # - Blank/empty tags are removed
    # - Tags are deduplicated case-insensitively
    #
    # @param conversation_id [String, Integer] The conversation ID
    # @param tag_names [Array<String>] Array of tag names to set (empty array removes all tags)
    # @return [Hash] Response data (empty on success)
    # @raise [ArgumentError] If tag_names is nil
    def update_tags(conversation_id, tag_names)
      validate_tags_input!(tag_names)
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
          log_info("Conversation #{conversation_id} moved to #{resolved}, retrying update_tags")
          context[:resolved_conversation_id] = resolved
          response = execute_request(:put, "conversations/#{resolved}/tags", payload)
        end
      end

      response_handler.handle(response, context: context)
    end

    # List conversations with optional filters
    #
    # @param mailbox [Integer, nil] Filter by mailbox ID (REQUIRED when using custom_fields)
    # @param status [String, nil] Filter by status: 'active', 'pending', 'closed', 'spam', 'all'
    # @param folder [Integer, nil] Filter by folder ID
    # @param query [String, nil] Search query (e.g., 'tag:urgent')
    # @param tag [String, nil] Filter by tag name
    # @param assigned_to [Integer, nil] Filter by user ID (0 = unassigned)
    # @param modified_since [String, nil] ISO 8601 timestamp to filter by modification date
    # @param number [Integer, nil] Filter by conversation number
    # @param custom_fields [Hash, nil] Custom field filters as { field_id => value } pairs
    # @param embed [Symbol, Array<Symbol>, nil] Related resources to embed (e.g., :threads)
    # @param page [Integer] Page number (default: 1)
    # @param per_page [Integer] Results per page (default: 25, max: 50)
    # @param sort_field [String] Sort field: 'createdAt', 'modifiedAt', 'number', etc. (default: 'createdAt')
    # @param sort_order [String] Sort order: 'asc' or 'desc' (default: 'desc')
    # @return [Hash] Response with _embedded.conversations and pagination info
    def list_conversations(mailbox: nil, status: nil, folder: nil, query: nil,
                           tag: nil, assigned_to: nil, modified_since: nil, number: nil,
                           custom_fields: nil, embed: nil,
                           page: 1, per_page: 25,
                           sort_field: "createdAt", sort_order: "desc")
      params = build_conversation_list_params(
        mailbox: mailbox, status: status, folder: folder, query: query,
        tag: tag, assigned_to: assigned_to, modified_since: modified_since, number: number,
        custom_fields: custom_fields, embed: embed,
        page: page, per_page: per_page, sort_field: sort_field, sort_order: sort_order
      )

      path = "conversations"
      path += "?#{URI.encode_www_form(params)}" if params.any?

      context = { operation: "list_conversations", params: params.except(:query) }
      response = execute_request(:get, path)
      response_handler.handle(response, context: context)
    end

    # =========================================================================
    # Customer Operations
    # =========================================================================

    # Get a customer by ID
    #
    # @param customer_id [String, Integer] The customer ID
    # @return [Hash] Customer data
    def get_customer(customer_id)
      context = { customer_id: customer_id, operation: "get_customer" }
      response = execute_request(:get, "customers/#{customer_id}")
      response_handler.handle(response, context: context)
    end

    # =========================================================================
    # Conversation Patch Operations
    # =========================================================================

    # Apply a patch operation to a conversation
    #
    # Help Scout uses JSON Patch-like format with a single operation object:
    #   - op: "replace", "remove", "move"
    #   - path: JSON pointer to the field (e.g., "/subject", "/status", "/assignTo")
    #   - value: new value (for replace operations)
    #
    # @example Update subject
    #   client.patch_conversation(123, "replace", "/subject", "New Subject")
    #
    # @example Using hash format
    #   client.patch_conversation(123, { op: "replace", path: "/status", value: "closed" })
    #
    # @example Assign to user
    #   client.patch_conversation(123, "replace", "/assignTo", user_id)
    #
    # @param conversation_id [String, Integer] The conversation ID
    # @param op_or_operation [String, Hash] Operation type OR complete operation hash
    # @param path [String, nil] JSON pointer path (when using string op)
    # @param value [Object, nil] New value (when using string op)
    # @return [Hash] Response data (empty on success)
    def patch_conversation(conversation_id, op_or_operation, path = nil, value = nil)
      operation = build_patch_operation(op_or_operation, path, value)
      context = {
        conversation_id: conversation_id,
        operation: "patch_conversation"
      }

      response = execute_patch_request("conversations/#{conversation_id}", operation)

      # Handle merged/moved conversations
      if response.status == 404
        resolved = resolve_moved_conversation(conversation_id)
        if resolved && resolved != conversation_id.to_s
          log_info("Conversation #{conversation_id} moved to #{resolved}, retrying patch_conversation")
          context[:resolved_conversation_id] = resolved
          response = execute_patch_request("conversations/#{resolved}", operation)
        end
      end

      response_handler.handle(response, context: context)
    end

    private

    attr_reader :token_manager, :connection_factory, :response_handler

    # =========================================================================
    # JSON Patch Helpers
    # =========================================================================

    # Build patch operation object
    #
    # Help Scout expects a single patch operation object, NOT an array.
    # Format: { op: "replace", path: "/field", value: "new value" }
    #
    # @param op_or_operation [String, Hash] Operation type OR complete operation hash
    # @param path [String, nil] JSON pointer path (when using string op)
    # @param value [Object, nil] New value (when using string op)
    # @return [Hash] Single patch operation
    def build_patch_operation(op_or_operation, path, value)
      if op_or_operation.is_a?(Hash)
        op_or_operation
      else
        # Single operation form: (op, path, value)
        operation = { op: op_or_operation, path: path }
        operation[:value] = value unless value.nil?
        operation
      end
    end

    # Execute a PATCH request
    #
    # Help Scout PATCH endpoint expects a single operation object (not an array).
    def execute_patch_request(path, operation, retry_on_401: true)
      token = token_manager.access_token

      response = connection.patch(path) do |req|
        req.headers["Authorization"] = "Bearer #{token}"
        req.headers["Accept"] = "application/hal+json"
        req.headers["Content-Type"] = "application/json"
        req.body = operation.to_json
      end

      # Auto-retry once on 401 (token may have been revoked externally)
      if response.status == 401 && retry_on_401
        log_info("Received 401, refreshing token and retrying")
        token_manager.invalidate!
        return execute_patch_request(path, operation, retry_on_401: false)
      end

      response
    rescue Faraday::TimeoutError => e
      raise_network_error("request timed out", e, :patch, path)
    rescue Faraday::ConnectionFailed => e
      raise_network_error("connection failed: #{e.message}", e, :patch, path)
    rescue Faraday::Error => e
      raise_network_error("network error: #{e.message}", e, :patch, path)
    end

    # =========================================================================
    # Request Execution
    # =========================================================================

    def execute_request(method, path, body = nil, retry_on_401: true)
      token = token_manager.access_token

      response = connection.public_send(method, path) do |req|
        req.headers["Authorization"] = "Bearer #{token}"
        req.headers["Accept"] = "application/hal+json"
        if body
          req.headers["Content-Type"] = "application/json"
          req.body = body.to_json
        end
      end

      # Auto-retry once on 401 (token may have been revoked externally)
      if response.status == 401 && retry_on_401
        log_info("Received 401, refreshing token and retrying")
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
      log_error("#{message}: #{method.to_s.upcase} #{path}")
      error = NetworkError.new("Help Scout API #{message}", original_error: original_error)
      capture_to_sentry(error, { method: method.to_s.upcase, path: path })
      raise error
    end

    # =========================================================================
    # Redirect Resolution
    # =========================================================================

    def follow_redirect(response, embed: nil)
      new_location = response.headers["Location"]
      return response unless new_location

      new_id = extract_conversation_id(new_location)
      return response unless new_id

      log_info("Following redirect to conversation #{new_id}")
      path = build_conversation_path(new_id, embed: embed)
      execute_request(:get, path)
    end

    def resolve_moved_conversation(conversation_id)
      response = execute_request(:get, "conversations/#{conversation_id}")

      case response.status
      when 301
        location = response.headers["Location"]
        extract_conversation_id(location) if location
      when 200
        conversation_id.to_s
      end
    rescue HelpScout::Error => e
      log_warn("Failed to resolve moved conversation #{conversation_id}: #{e.message}")
      nil
    end

    def extract_conversation_id(location)
      match = location.match(%r{/conversations/(\d+)})
      match[1] if match
    end

    # =========================================================================
    # Path Building
    # =========================================================================

    def build_conversation_path(conversation_id, embed: nil)
      path = "conversations/#{conversation_id}"
      path += "?embed=#{Array(embed).join(',')}" if embed.present?
      path
    end

    # Build query params for conversation list endpoint
    #
    # Supports all documented Help Scout List Conversations filters:
    # https://developer.helpscout.com/mailbox-api/endpoints/conversations/list/
    #
    # Note on custom_fields: The API expects customFieldsByIds as "id:value" pairs
    # (e.g., "123:blue,456:red") and REQUIRES a mailbox parameter when used.
    # Pass custom_fields as a hash: { 123 => "blue", 456 => "red" }
    def build_conversation_list_params(mailbox:, status:, folder:, query:, tag:, assigned_to:,
                                        modified_since:, number:, custom_fields:, embed:,
                                        page:, per_page:, sort_field:, sort_order:)
      params = {}
      params[:mailbox] = mailbox if mailbox.present?
      params[:status] = status if status.present?
      params[:folder] = folder if folder.present?
      params[:query] = query if query.present?
      params[:tag] = tag if tag.present?
      params[:assignedTo] = assigned_to if assigned_to.present? || assigned_to == 0
      params[:modifiedSince] = modified_since if modified_since.present?
      params[:number] = number if number.present?
      params[:customFieldsByIds] = build_custom_fields_param(custom_fields) if custom_fields.present?
      params[:embed] = Array(embed).join(",") if embed.present?
      params[:page] = page if page && page > 1
      params[:pageSize] = per_page if per_page && per_page != 25
      params[:sortField] = sort_field if sort_field.present?
      params[:sortOrder] = sort_order if sort_order.present?
      params
    end

    # Build customFieldsByIds param in the required "id:value" format
    #
    # Help Scout requires custom fields to be passed as comma-separated "id:value" pairs.
    # Additionally, a mailbox parameter is required when filtering by custom fields.
    #
    # @param custom_fields [Hash] Hash of field_id => value pairs (e.g., { 123 => "blue" })
    # @return [String] Formatted string like "123:blue,456:red"
    def build_custom_fields_param(custom_fields)
      return nil unless custom_fields.is_a?(Hash) && custom_fields.any?

      custom_fields.map { |id, value| "#{id}:#{value}" }.join(",")
    end

    # Build query params for generic list endpoints (customers, etc.)
    def build_list_params(page:, per_page:, sort_field: nil, sort_order: nil, **filters)
      params = {}
      filters.each do |key, value|
        params[key] = value if value.present?
      end
      params[:page] = page if page && page > 1
      params[:pageSize] = per_page if per_page && per_page != 25
      params[:sortField] = sort_field if sort_field.present?
      params[:sortOrder] = sort_order if sort_order.present?
      params
    end

    # =========================================================================
    # Tag Helpers
    # =========================================================================

    # Validate tag_names input
    #
    # @raise [ArgumentError] If tag_names is nil
    def validate_tags_input!(tag_names)
      if tag_names.nil?
        raise ArgumentError, "tag_names is required (use empty array to remove all tags)"
      end

      unless tag_names.respond_to?(:each)
        raise ArgumentError, "tag_names must be an array, got #{tag_names.class}"
      end
    end

    # Sanitize and deduplicate tags
    #
    # - Removes blank/empty entries (nil, "", "   ")
    # - Deduplicates case-insensitively, preserving first occurrence's casing
    # - Logs warning only when actual duplicate tags are removed
    #
    # @param tags [Array] Array of tag names (may contain nil/blank)
    # @return [Array<String>] Cleaned, deduplicated array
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

      log_warn("Removed #{blanks_removed} blank tag(s)") if blanks_removed > 0
      log_warn("Removed #{duplicates_removed} duplicate tag(s)") if duplicates_removed > 0

      result
    end

    # =========================================================================
    # Connection
    # =========================================================================

    def connection
      @connection ||= connection_factory.build_api_connection
    end

    # =========================================================================
    # Logging & Monitoring
    # =========================================================================

    def log_info(message)
      Rails.logger.info("[HelpScout::ApiClient] #{message}")
    end

    def log_warn(message)
      Rails.logger.warn("[HelpScout::ApiClient] #{message}")
    end

    def log_error(message)
      Rails.logger.error("[HelpScout::ApiClient] #{message}")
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
