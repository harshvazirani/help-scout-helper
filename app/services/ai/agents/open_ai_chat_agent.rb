# frozen_string_literal: true

require "openai"

module Ai
  module Agents
    class OpenAiChatAgent
      class AgentError < StandardError; end

      # Use gpt-4o-mini by default during development to limit API credit usage while iterating.
      DEFAULT_MODEL = "gpt-4o-mini"
      # Low temperature keeps responses predictable so development diffs are easy to reason about.
      DEFAULT_TEMPERATURE = 0.2
      # 1k tokens is more than enough for the structured JSON payload we expect from the LLM.
      DEFAULT_MAX_TOKENS = 1000
      # Start with a generous timeout while building so slower calls don't interrupt development feedback loops.
      DEFAULT_TIMEOUT = 120.0

      def initialize
        @client = OpenAI::Client.new(
          access_token: ENV.fetch("OPENAI_API_KEY"),
          request_timeout: DEFAULT_TIMEOUT
        )
        @model = ENV.fetch("LLM_MODEL", DEFAULT_MODEL)
      end

      # Send a chat request to OpenAI with JSON response format
      #
      # @param messages [Array<Hash>] Array of message hashes with :role and :content
      # @param temperature [Float] Sampling temperature (0.0-2.0)
      # @param max_tokens [Integer] Maximum tokens in response
      # @return [String] JSON string response
      # @raise [AgentError] on API failures
      def chat_json(messages, temperature: DEFAULT_TEMPERATURE, max_tokens: DEFAULT_MAX_TOKENS)
        response = @client.chat(
          parameters: {
            model: @model,
            temperature: temperature,
            max_tokens: max_tokens,
            messages: messages,
            response_format: { type: "json_object" }
          }
        )

        extract_content(response)
      rescue Faraday::Error, OpenAI::Error => e
        raise AgentError, "OpenAI API error: #{e.message}"
      rescue => e
        raise AgentError, "Unexpected error: #{e.message}"
      end

      private

      def extract_content(response)
        content = response.dig("choices", 0, "message", "content")

        if content.nil? || content.empty?
          raise AgentError, "Empty response from OpenAI"
        end

        content
      end
    end
  end
end
