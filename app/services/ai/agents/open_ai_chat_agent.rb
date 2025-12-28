# frozen_string_literal: true

require "openai"

module Ai
  module Agents
    class OpenAiChatAgent
      class AgentError < StandardError; end

      include ::Logging

      LOGGER_CONTEXT = "OpenAiChatAgent"

      DEFAULT_MODEL = "gpt-5.2" # Use gpt-5.2 by default during development
      DEFAULT_TEMPERATURE = 0.2 # Low temperature keeps responses predictable
      DEFAULT_MAX_COMPLETION_TOKENS = 1000 # Enough for the JSON payload we expect from the LLM
      DEFAULT_TIMEOUT = 60.0 # Start with a generous timeout

      def initialize
        access_token = ENV.fetch("OPENAI_API_KEY")

        @client = OpenAI::Client.new(
          access_token: access_token,
          request_timeout: DEFAULT_TIMEOUT
        )
        @model = ENV.fetch("LLM_MODEL", DEFAULT_MODEL)
      rescue KeyError
        raise AgentError, "Missing OPENAI_API_KEY environment variable"
      end

      # @param messages [Array<Hash>] Array of message hashes with :role and :content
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

        # We use string keys here to match the openai gem's return format.
        content = response.dig("choices", 0, "message", "content")

        if content.blank?
          raise AgentError, "Empty response from OpenAI"
        end

        content
      rescue Faraday::Error => e
        log_message(:error, "API error: #{e.class} - #{e.message}")
        log_message(:error, "Response body: #{e.response&.dig(:body)}")
        raise AgentError, "OpenAI API error: #{e.message}"
      rescue OpenAI::Error => e
        log_message(:error, "API error: #{e.class} - #{e.message}")
        raise AgentError, "OpenAI API error: #{e.message}"
      rescue => e
        log_message(:error, "Unexpected error: #{e.class} - #{e.message}")
        raise AgentError, "Unexpected error: #{e.message}"
      end
    end
  end
end
