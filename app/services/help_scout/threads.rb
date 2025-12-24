# frozen_string_literal: true

require_relative "api_client"

module HelpScout
  # Resource-focused facade for Help Scout Threads API
  # Delegates to ApiClient for actual HTTP operations.
  # @see https://developer.helpscout.com/mailbox-api/endpoints/conversations/threads/
  class Threads
    class << self
      def list(conversation_id)
        response = default_client.fetch_conversation_threads(conversation_id)
        embedded = response["_embedded"] || {}
        embedded["threads"] || []
      end

      def latest(conversation_id)
        threads = list(conversation_id)
        threads.first
      end

      def latest_customer(conversation_id)
        threads = list(conversation_id)
        threads.find { |t| t["type"] == "customer" }
      end

      def latest_agent_reply(conversation_id)
        threads = list(conversation_id)
        threads.find { |t| t["type"] == "message" }
      end

      # Useful for "multiple emails" enhancer detection.
      # Per Help Scout API docs, agent replies have type "message" (not "reply").
      def customer_messages_since_last_agent_reply(conversation_id)
        threads = list(conversation_id)
        count = 0

        threads.each do |thread|
          break if thread["type"] == "message"  # Agent reply found

          count += 1 if thread["type"] == "customer"
        end

        count
      end

      private

      def default_client
        @default_client ||= ApiClient.new
      end
    end
  end
end

