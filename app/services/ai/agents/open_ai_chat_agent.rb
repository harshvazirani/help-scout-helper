# frozen_string_literal: true

require "openai"

module Ai
  module Agents
    class OpenAiChatAgent
      class AgentError < StandardError; end

      # Use gpt-5.2 by default during development.
      DEFAULT_MODEL = "gpt-5.2"
      # Low temperature keeps responses predictable so development diffs are easy to reason about.
      DEFAULT_TEMPERATURE = 0.2
      # 1k tokens is more than enough for the structured JSON payload we expect from the LLM.
      DEFAULT_MAX_COMPLETION_TOKENS = 1000
      # Start with a generous timeout while building so slower calls don't interrupt development feedback loops.
      DEFAULT_TIMEOUT = 120.0

      def initialize
        @client = OpenAI::Client.new(
          access_token: ENV.fetch("OPENAI_API_KEY"),
          request_timeout: DEFAULT_TIMEOUT
        )
        @model = ENV.fetch("LLM_MODEL", DEFAULT_MODEL)
      end

      # @param messages [Array<Hash>] Array of message hashes with :role and :content
      # @param temperature [Float] Sampling temperature (0.0-2.0)
      # @param max_completion_tokens [Integer] Maximum tokens in response
      # @return [String] JSON string response
      # @raise [AgentError] on API failures
      def chat_json(messages, temperature: DEFAULT_TEMPERATURE, max_completion_tokens: DEFAULT_MAX_COMPLETION_TOKENS)
        response = @client.chat(
          parameters: {
            model: @model,
            temperature: temperature,
            max_completion_tokens: max_completion_tokens,
            messages: messages,
            response_format: { type: "json_object" }
          }
        )

        # The openai gem returns hash responses with string keys (external library convention).
        # We use string keys here to match the library's return format.
        content = response.dig("choices", 0, "message", "content")

        if content.nil? || content.empty?
          raise AgentError, "Empty response from OpenAI"
        end

        content
      rescue Faraday::Error, OpenAI::Error => e
        # Log the full error details for debugging
        Rails.logger.error("[OpenAiChatAgent] API error: #{e.class} - #{e.message}")
        if e.respond_to?(:response) && e.response
          Rails.logger.error("[OpenAiChatAgent] Response body: #{e.response[:body]}")
        end
        raise AgentError, "OpenAI API error: #{e.message}"
      rescue => e
        Rails.logger.error("[OpenAiChatAgent] Unexpected error: #{e.class} - #{e.message}")
        raise AgentError, "Unexpected error: #{e.message}"
      end
    end
  end
end
