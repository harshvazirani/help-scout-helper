# frozen_string_literal: true

require_relative "api_client"

module HelpScout
  # Resource-focused facade for Help Scout Threads API
  #
  # Provides an expressive interface modeled after the help_scout-sdk gem pattern.
  # Delegates to ApiClient for actual HTTP operations.
  #
  # Usage:
  #   # Using shared client (recommended for multi-request flows)
  #   client = HelpScout::ApiClient.new
  #   threads = HelpScout::Threads.new(client)
  #   thread_list = threads.list(conversation_id)
  #
  #   # Using class methods with default client
  #   thread_list = HelpScout::Threads.list(conversation_id)
  #
  # @see https://developer.helpscout.com/mailbox-api/endpoints/conversations/threads/
  class Threads
    class << self
      # List all threads for a conversation
      # @param conversation_id [String, Integer] The conversation ID
      # @return [Array<Hash>] Array of thread data
      def list(conversation_id)
        response = default_client.fetch_conversation_threads(conversation_id)
        extract_threads(response)
      end

      # Get the latest thread for a conversation
      # @param conversation_id [String, Integer] The conversation ID
      # @return [Hash, nil] Latest thread data or nil if no threads
      def latest(conversation_id)
        threads = list(conversation_id)
        threads.first
      end

      # Get the latest customer thread for a conversation
      # @param conversation_id [String, Integer] The conversation ID
      # @return [Hash, nil] Latest customer thread or nil
      def latest_customer(conversation_id)
        threads = list(conversation_id)
        threads.find { |t| t["type"] == "customer" }
      end

      # Get the latest agent reply for a conversation
      #
      # Per Help Scout API docs, agent replies have type "message" (not "reply").
      # Thread types are: customer, message, note, lineitem, phone, chat, etc.
      #
      # @param conversation_id [String, Integer] The conversation ID
      # @return [Hash, nil] Latest agent reply or nil
      def latest_agent_reply(conversation_id)
        threads = list(conversation_id)
        threads.find { |t| t["type"] == "message" }
      end

      # Count threads for a conversation
      # @param conversation_id [String, Integer] The conversation ID
      # @return [Integer] Number of threads
      def count(conversation_id)
        list(conversation_id).size
      end

      # Count customer messages since last agent reply
      #
      # Useful for "multiple emails" enhancer detection.
      # Per Help Scout API docs, agent replies have type "message" (not "reply").
      #
      # @param conversation_id [String, Integer] The conversation ID
      # @return [Integer] Number of customer messages since last agent reply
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

      def extract_threads(response)
        embedded = response["_embedded"] || {}
        embedded["threads"] || []
      end
    end

    # Instance-based interface for when you need to share a client

    def initialize(client = nil)
      @client = client || ApiClient.new
    end

    # List all threads for a conversation
    # @param conversation_id [String, Integer] The conversation ID
    # @return [Array<Hash>] Array of thread data
    def list(conversation_id)
      response = @client.fetch_conversation_threads(conversation_id)
      extract_threads(response)
    end

    # Get the latest thread for a conversation
    # @param conversation_id [String, Integer] The conversation ID
    # @return [Hash, nil] Latest thread data or nil if no threads
    def latest(conversation_id)
      list(conversation_id).first
    end

    # Get the latest customer thread for a conversation
    # @param conversation_id [String, Integer] The conversation ID
    # @return [Hash, nil] Latest customer thread or nil
    def latest_customer(conversation_id)
      list(conversation_id).find { |t| t["type"] == "customer" }
    end

    # Get the latest agent reply for a conversation
    #
    # Per Help Scout API docs, agent replies have type "message" (not "reply").
    #
    # @param conversation_id [String, Integer] The conversation ID
    # @return [Hash, nil] Latest agent reply or nil
    def latest_agent_reply(conversation_id)
      list(conversation_id).find { |t| t["type"] == "message" }
    end

    # Count customer messages since last agent reply
    #
    # Per Help Scout API docs, agent replies have type "message" (not "reply").
    #
    # @param conversation_id [String, Integer] The conversation ID
    # @return [Integer] Number of customer messages since last agent reply
    def customer_messages_since_last_agent_reply(conversation_id)
      threads = list(conversation_id)
      count = 0

      threads.each do |thread|
        break if thread["type"] == "message"

        count += 1 if thread["type"] == "customer"
      end

      count
    end

    private

    def extract_threads(response)
      embedded = response["_embedded"] || {}
      embedded["threads"] || []
    end
  end
end

