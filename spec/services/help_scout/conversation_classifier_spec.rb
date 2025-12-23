# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScout::ConversationClassifier do
  let(:api_key) { "test-api-key" }
  let(:classifier) { described_class.new(api_key: api_key) }

  let(:fixture_path) { Rails.root.join("spec/fixtures/conversations/sample_conversation.json") }
  let(:llm_fixtures) { JSON.parse(File.read(Rails.root.join("spec/fixtures/llm_responses.json"))) }

  let(:conversation_symbol_keys) { JSON.parse(File.read(fixture_path), symbolize_names: true) }
  let(:conversation_string_keys) { JSON.parse(File.read(fixture_path)) }

  let(:valid_llm_response) { llm_fixtures["valid_classification"].to_json }

  def stub_openai_response(content)
    stub_request(:post, "https://api.openai.com/v1/chat/completions")
      .to_return(
        status: 200,
        body: { "choices" => [{ "message" => { "content" => content } }] }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
  end

  describe "#classify" do
    context "with a valid LLM response" do
      before { stub_openai_response(valid_llm_response) }

      it "returns parsed classification result" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq("priority 5 incorporation pre-sales")
        expect(result[:enhancer_tags]).to include("priority enhancer time sensitive")
        expect(result[:confidence]).to eq(0.92)
        expect(result[:notes]).to be_present
      end

      it "works with string keys (real webhook payload)" do
        result = classifier.classify(conversation_string_keys)

        expect(result[:priority_tag]).to eq("priority 5 incorporation pre-sales")
      end

      it "sends correct prompt structure to LLM" do
        classifier.classify(conversation_symbol_keys)

        expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
          .with { |req|
            body = JSON.parse(req.body)
            messages = body["messages"]
            messages.size == 2 &&
              messages[0]["role"] == "system" &&
              messages[0]["content"].include?("priority tag") &&
              messages[1]["role"] == "user" &&
              messages[1]["content"].include?("Delaware C-Corp")
          }
      end
    end

    context "with invalid priority tag in response" do
      before { stub_openai_response(llm_fixtures["invalid_priority_tag"].to_json) }

      it "falls back to default priority tag" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq(HelpScout::TagConstants::DEFAULT_PRIORITY_TAG)
      end
    end

    context "with invalid enhancer tags in response" do
      before { stub_openai_response(llm_fixtures["invalid_enhancer_tags"].to_json) }

      it "keeps valid tags and drops invalid ones" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:enhancer_tags]).to include("priority enhancer time sensitive")
        expect(result[:enhancer_tags]).not_to include("priority enhancer unknown tag")
      end
    end

    context "with deterministic enhancers in response" do
      before { stub_openai_response(llm_fixtures["with_deterministic_enhancers"].to_json) }

      it "strips deterministic enhancers" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:enhancer_tags]).not_to include("priority enhancer 1+ day old")
        expect(result[:enhancer_tags]).to include("priority enhancer time sensitive")
      end
    end

    context "with markdown-wrapped response" do
      before { stub_openai_response(llm_fixtures["markdown_wrapped"]) }

      it "strips markdown and parses correctly" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq("priority 8 general")
        expect(result[:enhancer_tags]).to include("priority enhancer vip")
      end
    end

    context "with uppercase tags" do
      before { stub_openai_response(llm_fixtures["uppercase_tags"].to_json) }

      it "normalizes to canonical form" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq("priority 8 general")
        expect(result[:enhancer_tags]).to include("priority enhancer vip")
      end
    end

    context "with missing required fields" do
      before { stub_openai_response(llm_fixtures["missing_enhancer_tags"].to_json) }

      it "raises ParseError" do
        expect { classifier.classify(conversation_symbol_keys) }
          .to raise_error(HelpScout::ConversationClassifier::ParseError, /Missing required keys/)
      end
    end

    context "with empty priority tag" do
      before { stub_openai_response(llm_fixtures["empty_priority_tag"].to_json) }

      it "raises ParseError" do
        expect { classifier.classify(conversation_symbol_keys) }
          .to raise_error(HelpScout::ConversationClassifier::ParseError, /priority_tag cannot be empty/)
      end
    end

    context "with invalid JSON response" do
      before { stub_openai_response("not valid json {") }

      it "raises ParseError" do
        expect { classifier.classify(conversation_symbol_keys) }
          .to raise_error(HelpScout::ConversationClassifier::ParseError, /Invalid JSON/)
      end
    end

    context "when LLM returns an error" do
      before do
        stub_request(:post, "https://api.openai.com/v1/chat/completions")
          .to_return(status: 500, body: "Internal Server Error")
      end

      it "raises ClassificationError" do
        expect { classifier.classify(conversation_symbol_keys) }
          .to raise_error(HelpScout::ConversationClassifier::ClassificationError)
      end
    end

    context "when network times out" do
      before do
        stub_request(:post, "https://api.openai.com/v1/chat/completions")
          .to_timeout
      end

      it "raises ClassificationError" do
        expect { classifier.classify(conversation_symbol_keys) }
          .to raise_error(HelpScout::ConversationClassifier::ClassificationError)
      end
    end
  end

  describe "#classify_with_fallback" do
    context "with valid response" do
      before { stub_openai_response(valid_llm_response) }

      it "returns classification result" do
        result = classifier.classify_with_fallback(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq("priority 5 incorporation pre-sales")
      end
    end

    context "with LLM error" do
      before do
        stub_request(:post, "https://api.openai.com/v1/chat/completions")
          .to_return(status: 500, body: "Error")
      end

      it "returns fallback response" do
        result = classifier.classify_with_fallback(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq(HelpScout::TagConstants::DEFAULT_PRIORITY_TAG)
        expect(result[:enhancer_tags]).to eq([])
        expect(result[:confidence]).to eq(0.0)
      end
    end

    context "with parse error" do
      before { stub_openai_response("invalid json") }

      it "returns fallback response" do
        result = classifier.classify_with_fallback(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq(HelpScout::TagConstants::DEFAULT_PRIORITY_TAG)
      end
    end
  end

  describe "#fallback_response" do
    it "returns default priority tag" do
      expect(classifier.fallback_response[:priority_tag]).to eq(HelpScout::TagConstants::DEFAULT_PRIORITY_TAG)
    end

    it "returns empty enhancer tags" do
      expect(classifier.fallback_response[:enhancer_tags]).to eq([])
    end

    it "returns zero confidence" do
      expect(classifier.fallback_response[:confidence]).to eq(0.0)
    end
  end

  describe "prompt building" do
    before { stub_openai_response(valid_llm_response) }

    it "includes subject in prompt" do
      classifier.classify(conversation_symbol_keys)

      expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
        .with { |req|
          body = JSON.parse(req.body)
          body["messages"][1]["content"].include?("Question about Delaware C-Corp formation")
        }
    end

    it "includes thread content" do
      classifier.classify(conversation_symbol_keys)

      expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
        .with { |req|
          body = JSON.parse(req.body)
          content = body["messages"][1]["content"]
          content.include?("Customer (IN)") && content.include?("Agent (OUT)")
        }
    end

    it "includes all priority tags in system prompt" do
      classifier.classify(conversation_symbol_keys)

      expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
        .with { |req|
          body = JSON.parse(req.body)
          system = body["messages"][0]["content"]
          HelpScout::TagConstants::PRIORITY_TAGS.all? { |tag| system.include?(tag) }
        }
    end
  end

  describe "with custom agent" do
    let(:mock_agent) { instance_double(Ai::Agents::OpenAiChatAgent) }
    let(:classifier_with_agent) { described_class.new(agent: mock_agent) }

    it "uses the provided agent" do
      allow(mock_agent).to receive(:chat_json).and_return(valid_llm_response)

      result = classifier_with_agent.classify(conversation_symbol_keys)

      expect(result[:priority_tag]).to eq("priority 5 incorporation pre-sales")
      expect(mock_agent).to have_received(:chat_json)
    end
  end
end

