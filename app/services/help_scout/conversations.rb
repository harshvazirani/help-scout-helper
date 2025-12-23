# frozen_string_literal: true

require_relative "api_client"

module HelpScout
  # Resource-focused facade for Help Scout Conversations API
  #
  # Provides an expressive interface modeled after the help_scout-sdk gem pattern.
  # Delegates to ApiClient for actual HTTP operations.
  #
  # Usage:
  #   # Using shared client (recommended for multi-request flows)
  #   client = HelpScout::ApiClient.new
  #   conversations = HelpScout::Conversations.new(client)
  #   conversation = conversations.get(123)
  #
  #   # Using class methods with default client
  #   conversation = HelpScout::Conversations.get(123)
  #
  # @see https://developer.helpscout.com/mailbox-api/endpoints/conversations/
  class Conversations
    class << self
      # List conversations with optional filters
      #
      # Supports all documented Help Scout List Conversations filters.
      # Results are sorted by createdAt descending by default for deterministic ordering.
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
      # @return [Array<Hash>] Array of conversation data
      def list(mailbox: nil, status: nil, folder: nil, query: nil,
               tag: nil, assigned_to: nil, modified_since: nil, number: nil,
               custom_fields: nil, embed: nil,
               page: 1, per_page: 25, sort_field: "createdAt", sort_order: "desc")
        response = default_client.list_conversations(
          mailbox: mailbox, status: status, folder: folder, query: query,
          tag: tag, assigned_to: assigned_to, modified_since: modified_since, number: number,
          custom_fields: custom_fields, embed: embed,
          page: page, per_page: per_page, sort_field: sort_field, sort_order: sort_order
        )
        extract_conversations(response)
      end

      # List all unassigned conversations
      #
      # Returns conversations that have no assigned user.
      # Uses the assigned_to parameter with value 0 per Help Scout API docs.
      #
      # @param mailbox [Integer, nil] Filter by mailbox ID
      # @param status [String] Status filter (default: 'all' to include active, pending, closed)
      # @param page [Integer] Page number (default: 1)
      # @param per_page [Integer] Results per page (default: 25, max: 50)
      # @param sort_field [String] Sort field (default: 'createdAt')
      # @param sort_order [String] Sort order (default: 'desc')
      # @return [Array<Hash>] Array of unassigned conversation data
      def unassigned(mailbox: nil, status: "all", page: 1, per_page: 25,
                     sort_field: "createdAt", sort_order: "desc")
        list(mailbox: mailbox, status: status, assigned_to: 0,
             page: page, per_page: per_page, sort_field: sort_field, sort_order: sort_order)
      end

      # Fetch ALL unassigned conversations (paginating through all pages)
      #
      # Returns all conversations with no assigned user by automatically
      # fetching all pages. Use with caution for large result sets.
      #
      # @param mailbox [Integer, nil] Filter by mailbox ID
      # @param status [String] Status filter (default: 'all')
      # @param per_page [Integer] Results per page (default: 50 for efficiency)
      # @param sort_field [String] Sort field (default: 'createdAt')
      # @param sort_order [String] Sort order (default: 'desc')
      # @return [Array<Hash>] Array of all unassigned conversations
      def get_all_unassigned(mailbox: nil, status: "all", per_page: 50,
                             sort_field: "createdAt", sort_order: "desc")
        fetch_all_pages(
          mailbox: mailbox,
          status: status,
          assigned_to: 0,
          per_page: per_page,
          sort_field: sort_field,
          sort_order: sort_order
        )
      end

      # Get a conversation by ID
      # @param id [String, Integer] The conversation ID
      # @param embed [Symbol, Array<Symbol>, nil] Optional embed (e.g., :threads)
      # @return [Hash] Conversation data
      def get(id, embed: nil)
        default_client.get_conversation(id, embed: embed)
      end

      # Get a conversation with embedded threads
      # @param id [String, Integer] The conversation ID
      # @return [Hash] Conversation data with threads
      def get_with_threads(id)
        get(id, embed: :threads)
      end

      # Get tags for a conversation
      # @param id [String, Integer] The conversation ID
      # @return [Array<String>] Array of tag names
      def tags(id)
        default_client.list_tags(id)
      end

      # Update tags for a conversation (full replacement)
      # @param id [String, Integer] The conversation ID
      # @param tag_names [Array<String>] Array of tag names to set
      # @return [Hash] Response data (empty on success)
      def update_tags(id, tag_names)
        default_client.update_tags(id, tag_names)
      end

      # Apply a patch operation to a conversation
      #
      # @example Update subject
      #   Conversations.patch(123, "replace", "/subject", "New Subject")
      #
      # @example Update status
      #   Conversations.patch(123, "replace", "/status", "closed")
      #
      # @example Using hash format
      #   Conversations.patch(123, { op: "replace", path: "/status", value: "closed" })
      #
      # @param id [String, Integer] The conversation ID
      # @param op_or_operation [String, Hash] Operation type OR complete operation hash
      # @param path [String, nil] JSON pointer path (for string op form)
      # @param value [Object, nil] New value (for string op form)
      # @return [Hash] Response data (empty on success)
      def patch(id, op_or_operation, path = nil, value = nil)
        default_client.patch_conversation(id, op_or_operation, path, value)
      end

      # Convenience method to update a single field
      # @param id [String, Integer] The conversation ID
      # @param field [String, Symbol] Field name (e.g., :subject, :status)
      # @param value [Object] New value
      # @return [Hash] Response data (empty on success)
      def update(id, field, value)
        path = field.to_s.start_with?("/") ? field : "/#{field}"
        patch(id, "replace", path, value)
      end

      # Get a customer by ID
      # @param customer_id [String, Integer] The customer ID
      # @return [Hash] Customer data
      def get_customer(customer_id)
        default_client.get_customer(customer_id)
      end

      private

      def default_client
        @default_client ||= ApiClient.new
      end

      def extract_conversations(response)
        embedded = response["_embedded"] || {}
        embedded["conversations"] || []
      end

      # Fetch all pages of conversations matching the given filters
      #
      # @return [Array<Hash>] All conversations across all pages
      def fetch_all_pages(mailbox:, status:, assigned_to:, per_page:, sort_field:, sort_order:)
        all_conversations = []
        page = 1

        loop do
          response = default_client.list_conversations(
            mailbox: mailbox,
            status: status,
            assigned_to: assigned_to,
            page: page,
            per_page: per_page,
            sort_field: sort_field,
            sort_order: sort_order
          )

          conversations = extract_conversations(response)
          all_conversations.concat(conversations)

          # Check if there are more pages
          page_info = response["page"] || {}
          total_pages = page_info["totalPages"] || 1

          break if page >= total_pages

          page += 1
        end

        all_conversations
      end
    end

    # Instance-based interface for when you need to share a client

    def initialize(client = nil)
      @client = client || ApiClient.new
    end

    # List conversations with optional filters
    # @return [Array<Hash>] Array of conversation data
    def list(mailbox: nil, status: nil, folder: nil, query: nil,
             tag: nil, assigned_to: nil, modified_since: nil, number: nil,
             custom_fields: nil, embed: nil,
             page: 1, per_page: 25, sort_field: "createdAt", sort_order: "desc")
      response = @client.list_conversations(
        mailbox: mailbox, status: status, folder: folder, query: query,
        tag: tag, assigned_to: assigned_to, modified_since: modified_since, number: number,
        custom_fields: custom_fields, embed: embed,
        page: page, per_page: per_page, sort_field: sort_field, sort_order: sort_order
      )
      extract_conversations(response)
    end

    # List all unassigned conversations
    # @return [Array<Hash>] Array of unassigned conversation data
    def unassigned(mailbox: nil, status: "all", page: 1, per_page: 25,
                   sort_field: "createdAt", sort_order: "desc")
      list(mailbox: mailbox, status: status, assigned_to: 0,
           page: page, per_page: per_page, sort_field: sort_field, sort_order: sort_order)
    end

    # Fetch ALL unassigned conversations (paginating through all pages)
    # @return [Array<Hash>] Array of all unassigned conversations
    def get_all_unassigned(mailbox: nil, status: "all", per_page: 50,
                           sort_field: "createdAt", sort_order: "desc")
      fetch_all_pages(
        mailbox: mailbox,
        status: status,
        assigned_to: 0,
        per_page: per_page,
        sort_field: sort_field,
        sort_order: sort_order
      )
    end

    # Get a conversation by ID
    # @param id [String, Integer] The conversation ID
    # @param embed [Symbol, Array<Symbol>, nil] Optional embed (e.g., :threads)
    # @return [Hash] Conversation data
    def get(id, embed: nil)
      @client.get_conversation(id, embed: embed)
    end

    # Get a conversation with embedded threads
    # @param id [String, Integer] The conversation ID
    # @return [Hash] Conversation data with threads
    def get_with_threads(id)
      get(id, embed: :threads)
    end

    # Get tags for a conversation
    # @param id [String, Integer] The conversation ID
    # @return [Array<String>] Array of tag names
    def tags(id)
      @client.list_tags(id)
    end

    # Update tags for a conversation (full replacement)
    # @param id [String, Integer] The conversation ID
    # @param tag_names [Array<String>] Array of tag names to set
    # @return [Hash] Response data (empty on success)
    def update_tags(id, tag_names)
      @client.update_tags(id, tag_names)
    end

    # Apply a patch operation to a conversation
    # @param id [String, Integer] The conversation ID
    # @param op_or_operation [String, Hash] Operation type OR complete operation hash
    # @param path [String, nil] JSON pointer path (for string op form)
    # @param value [Object, nil] New value (for string op form)
    # @return [Hash] Response data (empty on success)
    def patch(id, op_or_operation, path = nil, value = nil)
      @client.patch_conversation(id, op_or_operation, path, value)
    end

    # Convenience method to update a single field
    # @param id [String, Integer] The conversation ID
    # @param field [String, Symbol] Field name (e.g., :subject, :status)
    # @param value [Object] New value
    # @return [Hash] Response data (empty on success)
    def update(id, field, value)
      path = field.to_s.start_with?("/") ? field : "/#{field}"
      patch(id, "replace", path, value)
    end

    # Get a customer by ID
    # @param customer_id [String, Integer] The customer ID
    # @return [Hash] Customer data
    def get_customer(customer_id)
      @client.get_customer(customer_id)
    end

    private

    def extract_conversations(response)
      embedded = response["_embedded"] || {}
      embedded["conversations"] || []
    end

    def fetch_all_pages(mailbox:, status:, assigned_to:, per_page:, sort_field:, sort_order:)
      all_conversations = []
      page = 1

      loop do
        response = @client.list_conversations(
          mailbox: mailbox,
          status: status,
          assigned_to: assigned_to,
          page: page,
          per_page: per_page,
          sort_field: sort_field,
          sort_order: sort_order
        )

        conversations = extract_conversations(response)
        all_conversations.concat(conversations)

        page_info = response["page"] || {}
        total_pages = page_info["totalPages"] || 1

        break if page >= total_pages

        page += 1
      end

      all_conversations
    end
  end
end

