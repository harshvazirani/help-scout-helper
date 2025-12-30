# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScout::ConversationTagger do
  let(:conversation_id) { 12345 }
  let(:access_token) { "test_access_token" }
  let(:tagger) { described_class.new(conversation_id) }

  let(:conversation_response) do
    {
      "id" => conversation_id,
      "subject" => "Test Conversation",
      "status" => "active",
      "tags" => [
        { "tag" => "existing-tag" },
        { "tag" => "priority 8 general" },
        { "tag" => "priority enhancer customer worried" }
      ],
      "_embedded" => {
        "threads" => [
          {
            "id" => 1,
            "type" => "customer",
            "body" => "I need help with incorporation",
            "createdAt" => 2.hours.ago.iso8601
          },
          {
            "id" => 2,
            "type" => "reply",
            "body" => "We can help with that",
            "createdAt" => 1.hour.ago.iso8601
          }
        ]
      }
    }
  end

  let(:classification_result) do
    {
      priority_tag: "priority 5 incorporation pre-sales",
      enhancer_tags_to_add: ["priority enhancer time sensitive"],
      enhancer_tags_to_remove: [],
      enhancer_tags: ["priority enhancer time sensitive", "priority enhancer customer worried"],
      confidence: 0.85,
      notes: "Customer asking about incorporation"
    }
  end

  before do
    stub_const("ENV", ENV.to_hash.merge(
      "HELPSCOUT_APP_ID" => "test_client_id",
      "HELPSCOUT_APP_SECRET" => "test_client_secret",
      "HELPSCOUT_TAGGER_DRY_RUN" => "false"
    ))

    # Stub OAuth token request
    stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
      .to_return(
        status: 200,
        body: { access_token: access_token, token_type: "bearer", expires_in: 172_800 }.to_json,
        headers: { "Content-Type" => "application/json" }
      )

    stub_request(:get, "https://api.helpscout.net/v2/conversations/#{conversation_id}?embed=threads")
      .to_return(status: 200, body: conversation_response.to_json)
  end

  describe "#call" do
    context "when there is new activity to process" do
      before do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
          .to_return(status: 204, body: "")

        allow_any_instance_of(HelpScout::ConversationClassifier)
          .to receive(:classify)
          .and_return(classification_result)
      end

      it "returns a processed result" do
        result = tagger.call

        expect(result.status).to eq(:processed)
        expect(result.priority_tag).to eq("priority 5 incorporation pre-sales")
        expect(result.tags_added).to be >= 0
        expect(result.tags_removed).to be >= 0
      end

      it "classifies the conversation" do
        expect_any_instance_of(HelpScout::ConversationClassifier)
          .to receive(:classify)
          .with(hash_including(id: conversation_id), anything)
          .and_return(classification_result)

        tagger.call
      end

      it "updates tags via API" do
        tagger.call

        expect(WebMock).to have_requested(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
          .with { |req| JSON.parse(req.body)["tags"].is_a?(Array) }
      end

      it "preserves unmanaged tags in final tag list" do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
          .with { |req| JSON.parse(req.body)["tags"].include?("existing-tag") }
          .to_return(status: 204, body: "")

        tagger.call

        expect(WebMock).to have_requested(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
      end

      it "creates or updates conversation tag state" do
        expect { tagger.call }.to change(HelpScoutConversationTagState, :count).by(1)

        state = HelpScoutConversationTagState.find_by(conversation_id: conversation_id)
        expect(state.last_run_status).to eq("ok")
        expect(state.last_applied_priority_tag).to include("priority")
      end

      it "preserves existing enhancer tags that LLM wants to keep" do
        classification_with_preservation = {
          priority_tag: "priority 5 incorporation pre-sales",
          enhancer_tags_to_add: ["priority enhancer time sensitive"],
          enhancer_tags_to_remove: [],
          enhancer_tags: ["priority enhancer time sensitive", "priority enhancer customer worried"],
          confidence: 0.85,
          notes: "Customer asking about incorporation"
        }

        allow_any_instance_of(HelpScout::ConversationClassifier)
          .to receive(:classify)
          .and_return(classification_with_preservation)

        stub_request(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
          .with { |req|
            tags = JSON.parse(req.body)["tags"]
            tags.include?("priority enhancer customer worried") &&
              tags.include?("priority enhancer time sensitive")
          }
          .to_return(status: 204, body: "")

        tagger.call

        expect(WebMock).to have_requested(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
      end

      it "removes enhancer tags that LLM wants removed" do
        classification_with_removal = {
          priority_tag: "priority 5 incorporation pre-sales",
          enhancer_tags_to_add: [],
          enhancer_tags_to_remove: ["priority enhancer customer worried"],
          enhancer_tags: [],
          confidence: 0.85,
          notes: "Customer is no longer worried"
        }

        allow_any_instance_of(HelpScout::ConversationClassifier)
          .to receive(:classify)
          .and_return(classification_with_removal)

        stub_request(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
          .with { |req|
            tags = JSON.parse(req.body)["tags"]
            !tags.include?("priority enhancer customer worried")
          }
          .to_return(status: 204, body: "")

        tagger.call

        expect(WebMock).to have_requested(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
      end
    end

    context "with idempotency check" do
      it "skips processing when activity is not newer than last run" do
        HelpScoutConversationTagState.create!(
          conversation_id: conversation_id,
          last_processed_activity_at: Time.current,
          last_run_status: :ok
        )

        expect_any_instance_of(HelpScout::ConversationClassifier).not_to receive(:classify)

        result = tagger.call

        expect(result.status).to eq(:skipped)
        expect(result.reason).to eq("no_new_activity")
      end

      it "records skipped status when idempotency check fails" do
        HelpScoutConversationTagState.create!(
          conversation_id: conversation_id,
          last_processed_activity_at: Time.current,
          last_run_status: :ok
        )

        tagger.call

        state = HelpScoutConversationTagState.find_by(conversation_id: conversation_id)
        expect(state.last_run_status).to eq("skipped")
      end

      it "processes when activity is newer than last run" do
        HelpScoutConversationTagState.create!(
          conversation_id: conversation_id,
          last_processed_activity_at: 1.day.ago,
          last_run_status: :ok
        )

        stub_request(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
          .to_return(status: 204, body: "")

        expect_any_instance_of(HelpScout::ConversationClassifier)
          .to receive(:classify)
          .and_return(classification_result)

        result = tagger.call

        expect(result.status).to eq(:processed)
      end
    end

    context "with dry run mode" do
      before do
        stub_const("ENV", ENV.to_hash.merge(
          "HELPSCOUT_APP_ID" => "test_client_id",
          "HELPSCOUT_APP_SECRET" => "test_client_secret",
          "HELPSCOUT_TAGGER_DRY_RUN" => "true"
        ))

        allow_any_instance_of(HelpScout::ConversationClassifier)
          .to receive(:classify)
          .and_return(classification_result)
      end

      it "does not update tags via API" do
        tagger.call

        expect(WebMock).not_to have_requested(:put, /tags/)
      end

      it "still returns a processed result" do
        result = tagger.call

        expect(result.status).to eq(:processed)
      end

      it "logs what would have been updated" do
        allow(Rails.logger).to receive(:info)
        expect(Rails.logger).to receive(:info).with(/\[HelpScout::ConversationTagger\] DRY RUN/).at_least(:once)

        tagger.call
      end
    end

    context "when API errors occur" do
      it "propagates HelpScout::NotFoundError" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/#{conversation_id}?embed=threads")
          .to_return(status: 404, body: "")

        expect { tagger.call }.to raise_error(HelpScout::NotFoundError)
      end

      it "propagates HelpScout::ServerError" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/#{conversation_id}?embed=threads")
          .to_return(status: 503, body: "")

        expect { tagger.call }.to raise_error(HelpScout::ServerError)
      end

      it "propagates HelpScout::RateLimitError" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/#{conversation_id}?embed=threads")
          .to_return(status: 429, headers: { "X-RateLimit-Retry-After" => "30" })

        expect { tagger.call }.to raise_error(HelpScout::RateLimitError)
      end
    end

    context "when LLM errors occur" do
      before do
        allow_any_instance_of(HelpScout::ConversationClassifier)
          .to receive(:classify)
          .and_raise(Ai::Agents::OpenAiChatAgent::AgentError, "Timeout")
      end

      it "propagates AgentError" do
        expect { tagger.call }.to raise_error(Ai::Agents::OpenAiChatAgent::AgentError)
      end
    end
  end

  describe "Result struct" do
    it "has expected attributes for processed status" do
      result = described_class::Result.new(
        status: :processed,
        priority_tag: "priority 5 foo",
        tags_added: 2,
        tags_removed: 1
      )

      expect(result.status).to eq(:processed)
      expect(result.priority_tag).to eq("priority 5 foo")
      expect(result.tags_added).to eq(2)
      expect(result.tags_removed).to eq(1)
      expect(result.reason).to be_nil
    end

    it "has expected attributes for skipped status" do
      result = described_class::Result.new(
        status: :skipped,
        reason: "no_new_activity"
      )

      expect(result.status).to eq(:skipped)
      expect(result.reason).to eq("no_new_activity")
      expect(result.priority_tag).to be_nil
    end
  end
end
