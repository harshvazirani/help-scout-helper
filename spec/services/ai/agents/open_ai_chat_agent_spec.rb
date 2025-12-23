# frozen_string_literal: true

require "rails_helper"

RSpec.describe Ai::Agents::OpenAiChatAgent do
  let(:api_key) { "test-api-key" }
  let(:model) { "gpt-4o-mini" }
  let(:agent) { described_class.new(api_key: api_key, model: model) }

  let(:messages) do
    [
      { role: "system", content: "You are a helpful assistant." },
      { role: "user", content: "Hello!" }
    ]
  end

  let(:valid_response_body) do
    {
      "choices" => [
        {
          "message" => {
            "content" => "Hello! How can I help you today?"
          }
        }
      ]
    }
  end

  describe "#chat" do
    context "when OpenAI returns a valid response" do
      before do
        stub_request(:post, "https://api.openai.com/v1/chat/completions")
          .with(headers: { "Authorization" => "Bearer #{api_key}" })
          .to_return(
            status: 200,
            body: valid_response_body.to_json,
            headers: { "Content-Type" => "application/json" }
          )
      end

      it "returns the content from the response" do
        result = agent.chat(messages)
        expect(result).to eq("Hello! How can I help you today?")
      end

      it "sends the correct model" do
        agent.chat(messages)

        expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
          .with { |req| JSON.parse(req.body)["model"] == model }
      end

      it "uses default temperature of 0.2" do
        agent.chat(messages)

        expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
          .with { |req| JSON.parse(req.body)["temperature"] == 0.2 }
      end

      it "allows custom temperature" do
        agent.chat(messages, temperature: 0.8)

        expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
          .with { |req| JSON.parse(req.body)["temperature"] == 0.8 }
      end

      it "allows custom max_tokens" do
        agent.chat(messages, max_tokens: 2000)

        expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
          .with { |req| JSON.parse(req.body)["max_tokens"] == 2000 }
      end
    end

    context "when OpenAI returns an empty response" do
      before do
        stub_request(:post, "https://api.openai.com/v1/chat/completions")
          .to_return(
            status: 200,
            body: { "choices" => [{ "message" => { "content" => "" } }] }.to_json,
            headers: { "Content-Type" => "application/json" }
          )
      end

      it "raises AgentError" do
        expect { agent.chat(messages) }
          .to raise_error(Ai::Agents::OpenAiChatAgent::AgentError, /Empty response/)
      end
    end

    context "when OpenAI returns a 500 error" do
      before do
        stub_request(:post, "https://api.openai.com/v1/chat/completions")
          .to_return(status: 500, body: "Internal Server Error")
      end

      it "raises AgentError" do
        expect { agent.chat(messages) }
          .to raise_error(Ai::Agents::OpenAiChatAgent::AgentError, /OpenAI API error/)
      end
    end

    context "when network request times out" do
      before do
        stub_request(:post, "https://api.openai.com/v1/chat/completions")
          .to_timeout
      end

      it "raises AgentError" do
        expect { agent.chat(messages) }
          .to raise_error(Ai::Agents::OpenAiChatAgent::AgentError)
      end
    end
  end

  describe "#chat_json" do
    before do
      stub_request(:post, "https://api.openai.com/v1/chat/completions")
        .to_return(
          status: 200,
          body: { "choices" => [{ "message" => { "content" => '{"key": "value"}' } }] }.to_json,
          headers: { "Content-Type" => "application/json" }
        )
    end

    it "requests JSON response format" do
      agent.chat_json(messages)

      expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
        .with { |req|
          body = JSON.parse(req.body)
          body["response_format"]["type"] == "json_object"
        }
    end

    it "returns the JSON string" do
      result = agent.chat_json(messages)
      expect(result).to eq('{"key": "value"}')
    end
  end

  describe "default configuration" do
    it "has default model of gpt-4o-mini" do
      expect(described_class::DEFAULT_MODEL).to eq("gpt-4o-mini")
    end

    it "has default temperature of 0.2" do
      expect(described_class::DEFAULT_TEMPERATURE).to eq(0.2)
    end

    it "has default max_tokens of 1000" do
      expect(described_class::DEFAULT_MAX_TOKENS).to eq(1000)
    end

    it "has default timeout of 120 seconds" do
      expect(described_class::DEFAULT_TIMEOUT).to eq(120.0)
    end
  end
end

