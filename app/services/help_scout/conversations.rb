# frozen_string_literal: true

require_relative "api_client"

module HelpScout
  # Resource-focused facade for Help Scout Conversations API
  # Delegates to ApiClient for actual HTTP operations.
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
        embedded = response["_embedded"] || {}
        embedded["conversations"] || []
      end

      # Fetch ALL unassigned conversations (paginating through all pages)
      # Use with caution for large result sets.
      #
      # @param per_page [Integer] Results per page (default: 50 for efficiency)
      # @return [Array<Hash>] Array of all unassigned conversations
      def get_all_unassigned(per_page: 50)
        fetch_all_pages(per_page: per_page)
      end

      # @param embed [Symbol, Array<Symbol>, nil] Optional embed (e.g., :threads)
      def get(id, embed: nil)
        default_client.get_conversation(id, embed: embed)
      end

      def get_with_threads(id)
        get(id, embed: :threads)
      end

      def tags(id)
        conversation = get(id)
        tags = conversation["tags"] || []
        tags.map { |t| t["tag"] || t["name"] }.compact
      end

      # Update tags for a conversation (full replacement)
      # @param tag_names [Array<String>]
      # @return [Hash] Response data (empty on success)
      def update_tags(id, tag_names)
        default_client.update_tags(id, tag_names)
      end

      def get_customer(customer_id)
        default_client.get_customer(customer_id)
      end

      private

      def default_client
        @default_client ||= ApiClient.new
      end

      # Fetch all pages of unassigned conversations
      #
      # @return [Array<Hash>] All unassigned conversations across all pages
      def fetch_all_pages(per_page:)
        all_conversations = []
        page = 1

        loop do
          response = default_client.fetch_unassigned_conversations(page: page, per_page: per_page)
          embedded = response["_embedded"] || {}
          conversations = embedded["conversations"] || []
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
  end
end

