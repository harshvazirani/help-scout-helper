# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScout::ConversationClassifier do
  let(:api_key) { "test-api-key" }

  let(:fixture_path) { Rails.root.join("spec/fixtures/conversations/sample_conversation.json") }
  let(:llm_fixtures) { JSON.parse(File.read(Rails.root.join("spec/fixtures/llm_responses.json"))) }

  let(:conversation_symbol_keys) { JSON.parse(File.read(fixture_path), symbolize_names: true) }
  let(:conversation_string_keys) { JSON.parse(File.read(fixture_path)) }

  let(:valid_llm_response) { llm_fixtures["valid_classification"].to_json }

  before do
    stub_const("ENV", ENV.to_hash.merge("OPENAI_API_KEY" => api_key).except("LLM_MODEL"))
  end

  let(:classifier) { described_class.new }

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

      it "returns parsed classification result with enhancers to add" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq("priority 5 incorporation pre-sales")
        expect(result[:enhancer_tags_to_add]).to include("priority enhancer time sensitive")
        expect(result[:enhancer_tags_to_remove]).to eq([])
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

      it "accepts custom current_time parameter" do
        frozen_time = Time.utc(2025, 12, 25, 10, 30)
        classifier.classify(conversation_symbol_keys, current_time: frozen_time)

        expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
          .with { |req|
            body = JSON.parse(req.body)
            body["messages"][1]["content"].include?("2025-12-25 10:30 UTC (Thursday)")
          }
      end
    end

    context "with no enhancers in response" do
      before { stub_openai_response(llm_fixtures["no_enhancers"].to_json) }

      it "returns empty add/remove arrays when no enhancers active" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:enhancer_tags_to_add]).to eq([])
        expect(result[:enhancer_tags_to_remove]).to eq([])
      end
    end

    context "diff logic - computing add/remove from active tags" do
      let(:conversation_with_existing_tags) do
        conv = conversation_symbol_keys.dup
        conv[:tags] = [
          { tag: "priority enhancer customer worried" },
          { tag: "priority enhancer request info" }
        ]
        conv
      end

      before { stub_openai_response(llm_fixtures["valid_classification"].to_json) }

      it "computes tags to add (new in active, not in current)" do
        # LLM says active: ["time sensitive"]
        # Current tags: ["customer worried", "request info"]
        # Expected to add: ["time sensitive"]
        result = classifier.classify(conversation_with_existing_tags)

        expect(result[:enhancer_tags_to_add]).to eq(["priority enhancer time sensitive"])
      end

      it "computes tags to remove (in current, not in active)" do
        # LLM says active: ["time sensitive"]
        # Current tags: ["customer worried", "request info"]
        # Expected to remove: ["customer worried", "request info"]
        result = classifier.classify(conversation_with_existing_tags)

        expect(result[:enhancer_tags_to_remove]).to contain_exactly(
          "priority enhancer customer worried",
          "priority enhancer request info"
        )
      end
    end

    context "diff logic - preserving existing tags that are still active" do
      let(:conversation_with_existing_tags) do
        conv = conversation_symbol_keys.dup
        conv[:tags] = [
          { tag: "priority enhancer time sensitive" }
        ]
        conv
      end

      before { stub_openai_response(llm_fixtures["valid_classification"].to_json) }

      it "does not add or remove tags that are both current and active" do
        # LLM says active: ["time sensitive"]
        # Current tags: ["time sensitive"]
        # Expected to add: []
        # Expected to remove: []
        result = classifier.classify(conversation_with_existing_tags)

        expect(result[:enhancer_tags_to_add]).to eq([])
        expect(result[:enhancer_tags_to_remove]).to eq([])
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

        expect(result[:enhancer_tags_to_add]).to include("priority enhancer time sensitive")
        expect(result[:enhancer_tags_to_add]).not_to include("priority enhancer unknown tag")
      end
    end

    context "with deterministic enhancers in response" do
      before { stub_openai_response(llm_fixtures["with_deterministic_enhancers"].to_json) }

      it "strips deterministic enhancers from active tags" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:enhancer_tags_to_add]).not_to include("priority enhancer 1+ day old")
        expect(result[:enhancer_tags_to_add]).to include("priority enhancer time sensitive")
      end
    end

    context "with markdown-wrapped response" do
      before { stub_openai_response(llm_fixtures["markdown_wrapped"]) }

      it "strips markdown and parses correctly" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq("priority 8 general")
        expect(result[:enhancer_tags_to_add]).to include("priority enhancer vip")
      end
    end

    context "with uppercase tags" do
      before { stub_openai_response(llm_fixtures["uppercase_tags"].to_json) }

      it "normalizes to canonical form" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq("priority 8 general")
        expect(result[:enhancer_tags_to_add]).to include("priority enhancer vip")
      end
    end

    context "with missing active_enhancer_tags" do
      before { stub_openai_response(llm_fixtures["missing_active_enhancer_tags"].to_json) }

      it "returns fallback response" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq(HelpScout::TagConstants::DEFAULT_PRIORITY_TAG)
        expect(result[:enhancer_tags_to_add]).to eq([])
        expect(result[:enhancer_tags_to_remove]).to eq([])
        expect(result[:confidence]).to eq(0.0)
      end
    end

    context "with empty priority tag" do
      before { stub_openai_response(llm_fixtures["empty_priority_tag"].to_json) }

      it "returns fallback response" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq(HelpScout::TagConstants::DEFAULT_PRIORITY_TAG)
        expect(result[:enhancer_tags_to_add]).to eq([])
        expect(result[:enhancer_tags_to_remove]).to eq([])
        expect(result[:confidence]).to eq(0.0)
      end
    end

    context "with invalid JSON response" do
      before { stub_openai_response("not valid json {") }

      it "returns fallback response" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq(HelpScout::TagConstants::DEFAULT_PRIORITY_TAG)
        expect(result[:enhancer_tags_to_add]).to eq([])
        expect(result[:enhancer_tags_to_remove]).to eq([])
        expect(result[:confidence]).to eq(0.0)
      end
    end

    context "when LLM returns an error" do
      before do
        stub_request(:post, "https://api.openai.com/v1/chat/completions")
          .to_return(status: 500, body: "Internal Server Error")
      end

      it "returns fallback response" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq(HelpScout::TagConstants::DEFAULT_PRIORITY_TAG)
        expect(result[:enhancer_tags_to_add]).to eq([])
        expect(result[:enhancer_tags_to_remove]).to eq([])
        expect(result[:confidence]).to eq(0.0)
      end
    end

    context "when network times out" do
      before do
        stub_request(:post, "https://api.openai.com/v1/chat/completions")
          .to_timeout
      end

      it "returns fallback response" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq(HelpScout::TagConstants::DEFAULT_PRIORITY_TAG)
        expect(result[:enhancer_tags_to_add]).to eq([])
        expect(result[:enhancer_tags_to_remove]).to eq([])
        expect(result[:confidence]).to eq(0.0)
      end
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

    it "includes current time in user prompt" do
      classifier.classify(conversation_symbol_keys)

      expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
        .with { |req|
          body = JSON.parse(req.body)
          user_prompt = body["messages"][1]["content"]
          user_prompt.include?("Current time:") && user_prompt.include?("UTC")
        }
    end

    it "includes active_enhancer_tags format guidance in system prompt" do
      classifier.classify(conversation_symbol_keys)

      expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
        .with { |req|
          body = JSON.parse(req.body)
          system = body["messages"][0]["content"]
          system.include?("active_enhancer_tags")
        }
    end
  end
end
