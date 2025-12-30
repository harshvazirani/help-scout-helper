# frozen_string_literal: true

module HelpScout
  # Resource-focused facade, delegates to ApiClient
  # @see https://developer.helpscout.com/mailbox-api/endpoints/conversations/
  class Conversations
    IGNORE_THREAD_TYPES = %w[lineitem forwardparent forwardchild].to_set.freeze

    class << self
      # Fetch unassigned conversations (paginating through all pages)
      # Use with max_pages for large result sets.
      def get_all_unassigned(per_page: 25, max_pages: nil)
        all_conversations = []
        page = 1

        loop do
          response = default_client.fetch_unassigned_conversations(page:, per_page:)
          conversations = response&.dig(:_embedded, :conversations) || []
          all_conversations.concat(conversations)

          total_pages = response&.dig(:page, :total_pages) || 1
          break if page >= [total_pages, max_pages].compact.min

          page += 1
        end

        all_conversations
      end

      # @param embed [Symbol, nil] Default embed :threads
      def get(id, embed: :threads)
        default_client.get_conversation(id, embed:)
      end

      def update_tags(id, tag_names)
        default_client.update_tags(id, tag_names)
      end

      def default_client
        @default_client ||= HelpScout::ApiClient.new
      end
    end

    # Instance methods - fetch conversation data once and memoize for multiple operations
    attr_reader :conversation_id

    def initialize(conversation_id)
      @conversation_id = conversation_id
    end

    # Memoized conversation data with embedded threads
    def conversation
      @conversation ||= self.class.get(conversation_id)
    end

    def customer
      @customer ||= begin
                      customer_id = conversation.dig(:primary_customer, :id)
                      customer_id.present? ? self.class.default_client.get_customer(customer_id) : {}
                    end
    end

    def threads
      @threads ||= Array(conversation.dig(:_embedded, :threads))
                     .reject { |t| IGNORE_THREAD_TYPES.include?(t[:type]) }
                     .sort_by { |t| t[:created_at]&.to_time || Time.zone.at(0) }
    end

    def tags
      Array(conversation[:tags]).filter_map { |t| t[:tag] }
    end

    def update_tags!(tag_names)
      self.class.default_client.update_tags(conversation_id, tag_names)
    end

    def customer_waiting_since # Intentionally avoiding the :customer_waiting_since field help scout returns
      return unless threads.last && customer_thread?(threads.last)

      threads.last[:created_at].to_time
    end

    def latest_customer_thread
      threads.reverse_each.find { |t| customer_thread?(t) }
    end

    def latest_agent_reply
      threads.reverse_each.find { |t| agent_thread?(t) }
    end

    def unreplied_customer_messages(channel_filter = nil)
      threads.reverse_each
             .take_while { |t| !agent_thread?(t) }
             .count { |t| customer_thread?(t) && (channel_filter.blank? || t.dig(:source, :type) == channel_filter) }
    end

    private

    # Helper predicates make the main logic read like English
    def customer_thread?(thread)
      thread.dig(:source, :via) == "customer"
    end

    def agent_thread?(thread)
      thread.dig(:source, :via) == "user"
    end
  end
end
