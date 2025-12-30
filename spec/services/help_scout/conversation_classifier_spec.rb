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

  # Normalize customer object from Help Scout API format (first/last, jobTitle) to format expected by implementation (first_name/last_name, job_title)
  def normalize_customer(customer)
    return nil if customer.nil?

    normalized = customer.dup
    normalized[:first_name] = normalized.delete(:first) if normalized.key?(:first)
    normalized[:last_name] = normalized.delete(:last) if normalized.key?(:last)
    normalized[:job_title] = normalized.delete(:jobTitle) if normalized.key?(:jobTitle)
    normalized
  end

  describe "#classify" do
    context "with a valid LLM response" do
      before { stub_openai_response(valid_llm_response) }

      it "returns parsed classification result with suggested enhancers" do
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

      it "includes customer information in the prompt" do
        customer = normalize_customer(conversation_symbol_keys[:primaryCustomer])
        classifier.classify(conversation_symbol_keys, customer)

        expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
          .with { |req|
            body = JSON.parse(req.body)
            user_message = body["messages"].find { |m| m["role"] == "user" }
            user_message["content"].include?("Customer Information") &&
              user_message["content"].include?("Jane Founder")
          }
      end
    end

    context "with no enhancers in response" do
      before { stub_openai_response(llm_fixtures["no_enhancers"].to_json) }

      it "returns empty array when no enhancers active" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:enhancer_tags]).to eq([])
      end
    end

    context "with existing tags" do
      let(:conversation_with_existing_tags) do
        conv = conversation_symbol_keys.dup
        conv[:tags] = [
          { tag: "priority enhancer customer worried" },
          { tag: "priority enhancer request info" }
        ]
        conv
      end

      before { stub_openai_response(llm_fixtures["valid_classification"].to_json) }

      it "returns all active enhancers from LLM" do
        # LLM says active: ["time sensitive"]
        # Returns all active tags regardless of current tags
        result = classifier.classify(conversation_with_existing_tags)

        expect(result[:enhancer_tags]).to eq(["priority enhancer time sensitive"])
      end
    end

    context "with invalid priority tag in response" do
      before { stub_openai_response(llm_fixtures["invalid_priority_tag"].to_json) }

      it "returns default priority tag" do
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

      it "strips deterministic enhancers from active tags" do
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

    context "with missing active_enhancer_tags" do
      before { stub_openai_response(llm_fixtures["missing_active_enhancer_tags"].to_json) }

      it "raises ClassificationError" do
        expect {
          classifier.classify(conversation_symbol_keys)
        }.to raise_error(HelpScout::ConversationClassifier::ClassificationError, /Missing required keys: active_enhancer_tags/)
      end
    end

    context "with empty priority tag" do
      before { stub_openai_response(llm_fixtures["empty_priority_tag"].to_json) }

      it "returns default priority tag" do
        result = classifier.classify(conversation_symbol_keys)

        expect(result[:priority_tag]).to eq(HelpScout::TagConstants::DEFAULT_PRIORITY_TAG)
      end
    end

    context "with invalid JSON response" do
      before { stub_openai_response("not valid json {") }

      it "raises ClassificationError" do
        expect {
          classifier.classify(conversation_symbol_keys)
        }.to raise_error(HelpScout::ConversationClassifier::ClassificationError, /LLM Response Validation Failed/)
      end
    end

    context "when LLM returns an error" do
      before do
        stub_request(:post, "https://api.openai.com/v1/chat/completions")
          .to_return(status: 500, body: "Internal Server Error")
      end

      it "raises ClassificationError" do
        expect {
          classifier.classify(conversation_symbol_keys)
        }.to raise_error(HelpScout::ConversationClassifier::ClassificationError, /OpenAI API error/)
      end
    end

    context "when network times out" do
      before do
        stub_request(:post, "https://api.openai.com/v1/chat/completions")
          .to_timeout
      end

      it "raises ClassificationError" do
        expect {
          classifier.classify(conversation_symbol_keys)
        }.to raise_error(HelpScout::ConversationClassifier::ClassificationError, /execution expired/)
      end
    end

    context "with customer information" do
      before { stub_openai_response(valid_llm_response) }

      it "includes customer info when customer object is provided" do
        customer = normalize_customer({
          id: 12345,
          first: "John",
          last: "Doe"
        })

        classifier.classify(conversation_symbol_keys, customer)

        expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
          .with { |req|
            body = JSON.parse(req.body)
            user_message = body["messages"].find { |m| m["role"] == "user" }
            user_message["content"].include?("Name: John Doe")
          }
      end

      it "handles missing customer information gracefully" do
        classifier.classify(conversation_symbol_keys, nil)

        expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
          .with { |req|
            body = JSON.parse(req.body)
            user_message = body["messages"].find { |m| m["role"] == "user" }
            user_message["content"].include?("Not available")
          }
      end

      it "includes job title when present" do
        customer = normalize_customer({
          id: 12345,
          first: "John",
          last: "Doe",
          jobTitle: "CEO"
        })

        classifier.classify(conversation_symbol_keys, customer)

        expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
          .with { |req|
            body = JSON.parse(req.body)
            user_message = body["messages"].find { |m| m["role"] == "user" }
            user_message["content"].include?("Job Title: CEO")
          }
      end

      it "includes organization information when present" do
        customer = normalize_customer({
          id: 12345,
          first: "John",
          last: "Doe",
          organization: "Acme Corp",
          organizationId: 35
        })

        classifier.classify(conversation_symbol_keys, customer)

        expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
          .with { |req|
            body = JSON.parse(req.body)
            user_message = body["messages"].find { |m| m["role"] == "user" }
            user_message["content"].include?("Organization: Acme Corp")
          }
      end

      it "includes background/notes when present" do
        customer = normalize_customer({
          id: 12345,
          first: "John",
          last: "Doe",
          background: "VIP customer with special handling requirements"
        })

        classifier.classify(conversation_symbol_keys, customer)

        expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
          .with { |req|
            body = JSON.parse(req.body)
            user_message = body["messages"].find { |m| m["role"] == "user" }
            user_message["content"].include?("Notes:") &&
              user_message["content"].include?("VIP customer")
          }
      end

      it "handles customer with only name" do
        customer = normalize_customer({
          id: 12345,
          first: "John",
          last: "Doe"
        })

        classifier.classify(conversation_symbol_keys, customer)

        expect(WebMock).to have_requested(:post, "https://api.openai.com/v1/chat/completions")
          .with { |req|
            body = JSON.parse(req.body)
            user_message = body["messages"].find { |m| m["role"] == "user" }
            user_message["content"].include?("Name: John Doe")
          }
      end
    end
  end
end
