# frozen_string_literal: true

module HelpScout
  # Resource-focused facade for Help Scout Conversations API
  # Delegates to ApiClient for actual HTTP operations.
  #
  # Usage:
  #
  #   # Class methods (stateless operations)
  #   conversations = HelpScout::Conversations.unassigned(page: 1)
  #   conversation_data = HelpScout::Conversations.get(123)
  #   HelpScout::Conversations.update_tags(123, ["urgent", "billing"])
  #
  #   # Instance methods (for conversation operations - memoizes API calls)
  #   conversation = HelpScout::Conversations.new(123)
  #   threads = conversation.threads              # API call (memoized)
  #   latest = conversation.latest_thread         # No API call - uses cached data
  #   customer_thread = conversation.latest_customer_thread  # No API call - uses cached data
  #   agent = conversation.latest_agent_reply     # No API call - uses cached data
  #   tags = conversation.tags                    # No API call - uses cached data
  #   customer = conversation.customer            # API call (memoized)
  #
  # @see https://developer.helpscout.com/mailbox-api/endpoints/conversations/
  class Conversations
    class << self
      # Returns active, unassigned conversations sorted by creation date (oldest first).
      #
      # @param page [Integer] Page number (default: 1)
      # @param per_page [Integer] Results per page (default: 25, max: 50)
      # @return [Array<Hash>] Array of unassigned conversation data
      def unassigned(page: 1, per_page: 25)
        response = default_client.fetch_unassigned_conversations(page: page, per_page: per_page)
        response&.dig(:_embedded, :conversations) || []
      end

      # Fetch ALL unassigned conversations (paginating through all pages)
      # Use with caution for large result sets.
      #
      # @param per_page [Integer] Results per page (default: 50 for efficiency)
      # @return [Array<Hash>] Array of all unassigned conversations
      def get_all_unassigned(per_page: 50)
        all_conversations = []
        page = 1

        loop do
          response = default_client.fetch_unassigned_conversations(page: page, per_page: per_page)
          conversations = response&.dig(:_embedded, :conversations) || []
          all_conversations.concat(conversations)

          total_pages = response&.dig(:page, :totalPages) || 1
          break if page >= total_pages

          page += 1
        end

        all_conversations
      end

      # @param embed [Symbol, Array<Symbol>, nil] Default embed :threads
      def get(id, embed: :threads)
        default_client.get_conversation(id, embed: embed)
      end

      # Update tags for a conversation (full replacement)
      # @param tag_names [Array<String>]
      # @return [Hash] Response data (empty on success)
      def update_tags(id, tag_names)
        default_client.update_tags(id, tag_names)
      end

      private

      def default_client
        @default_client ||= HelpScout::ApiClient.new
      end
    end

    # Instance methods - fetch conversation data once and memoize for multiple operations
    attr_reader :conversation_id

    def initialize(conversation_id, client: HelpScout::ApiClient.new)
      @conversation_id = conversation_id
      @client = client
    end

    # Memoized conversation data with embedded threads
    def conversation
      @conversation ||= @client.get_conversation(@conversation_id, embed: :threads)
    end

    def customer
      @customer ||= begin
                      customer_id = conversation.dig(:primaryCustomer, :id)
                      customer_id.present? ? @client.get_customer(customer_id) : {}
                    end
    end

    def threads
      @threads ||= begin
        embedded = conversation[:_embedded] || {}
        embedded[:threads] || []
      end
    end

    def tags
      tag_objects = conversation[:tags] || []
      tag_objects.map { |t| t[:tag] || t[:name] }.compact
    end

    def latest_thread
      threads.first
    end

    def latest_customer_thread
      threads.find { |t| t[:type] == "customer" }
    end

    def latest_agent_reply
      threads.find { |t| t[:type] == "message" }
    end

    def customer_messages_since_last_agent_reply
      count = 0

      threads.each do |thread|
        break if thread[:type] == "message"  # Agent reply found

        count += 1 if thread[:type] == "customer"
      end

      count
    end
  end
end

