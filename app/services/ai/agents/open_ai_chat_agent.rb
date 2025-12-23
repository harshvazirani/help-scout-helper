# frozen_string_literal: true

require "openai"

module Ai
  module Agents
    class OpenAiChatAgent
      class AgentError < StandardError; end

      DEFAULT_MODEL = "gpt-4o-mini"
      DEFAULT_TEMPERATURE = 0.2
      DEFAULT_MAX_TOKENS = 1000
      DEFAULT_TIMEOUT = 120.0

      def initialize(
        api_key: ENV.fetch("OPENAI_API_KEY"),
        model: ENV.fetch("LLM_MODEL", DEFAULT_MODEL),
        timeout: DEFAULT_TIMEOUT
      )
        @client = OpenAI::Client.new(
          access_token: api_key,
          request_timeout: timeout
        )
        @model = model
      end

      # Send a chat request to OpenAI
      #
      # @param messages [Array<Hash>] Array of message hashes with :role and :content
      # @param temperature [Float] Sampling temperature (0.0-2.0)
      # @param max_tokens [Integer] Maximum tokens in response
      # @param options [Hash] Additional parameters (e.g., response_format)
      # @return [String] The assistant's response content
      # @raise [AgentError] on API failures
      def chat(messages, temperature: DEFAULT_TEMPERATURE, max_tokens: DEFAULT_MAX_TOKENS, **options)
        response = @client.chat(
          parameters: {
            model: @model,
            temperature: temperature,
            max_tokens: max_tokens,
            messages: messages,
            **options
          }
        )

        extract_content(response)
      rescue Faraday::Error, OpenAI::Error => e
        raise AgentError, "OpenAI API error: #{e.message}"
      rescue => e
        raise AgentError, "Unexpected error: #{e.message}"
      end

      # Convenience method for JSON responses
      #
      # @param messages [Array<Hash>] Array of message hashes
      # @param options [Hash] Additional parameters
      # @return [String] JSON string response
      def chat_json(messages, **options)
        chat(messages, response_format: { type: "json_object" }, **options)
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

