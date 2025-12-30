# frozen_string_literal: true

require "rails_helper"
require "sidekiq/testing"

RSpec.describe HelpScoutCategorizeConversationJob, type: :job do
  let(:conversation_id) { 12345 }
  let(:delivery) { HelpScoutWebhookDelivery.create!(conversation_id: conversation_id, event_name: "convo.created", received_at: Time.current, status: :enqueued) }
  let(:access_token) { "test_access_token" }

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
      confidence: 0.85,
      notes: "Customer asking about incorporation"
    }
  end

  before do
    Sidekiq::Testing.inline!

    stub_const("ENV", ENV.to_hash.merge(
      "HELPSCOUT_APP_ID" => "test_client_id",
      "HELPSCOUT_APP_SECRET" => "test_client_secret",
      "HELPSCOUT_TAGGER_ENABLED" => "true",
      "HELPSCOUT_TAGGER_DRY_RUN" => "false"
    ))

    # Stub OAuth token request
    stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
      .to_return(
        status: 200,
        body: { access_token: access_token, token_type: "bearer", expires_in: 172_800 }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
  end

  after do
    Sidekiq::Testing.fake!
  end

  describe "#perform" do
    context "with successful classification" do
      before do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/#{conversation_id}?embed=threads")
          .to_return(status: 200, body: conversation_response.to_json)

        stub_request(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
          .to_return(status: 204, body: "")

        allow_any_instance_of(HelpScout::ConversationClassifier)
          .to receive(:classify)
          .and_return(classification_result)
      end

      it "fetches the conversation with embedded threads" do
        described_class.perform_async(conversation_id)

        expect(WebMock).to have_requested(:get, "https://api.helpscout.net/v2/conversations/#{conversation_id}?embed=threads")
      end

      it "classifies the conversation" do
        expect_any_instance_of(HelpScout::ConversationClassifier)
          .to receive(:classify)
          .with(hash_including(id: conversation_id), anything)
          .and_return(classification_result)

        described_class.perform_async(conversation_id)
      end

      it "updates tags via API" do
        described_class.perform_async(conversation_id)

        expect(WebMock).to have_requested(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
          .with { |req| JSON.parse(req.body)["tags"].is_a?(Array) }
      end

      it "preserves unmanaged tags in final tag list" do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
          .with { |req| JSON.parse(req.body)["tags"].include?("existing-tag") }
          .to_return(status: 204, body: "")

        described_class.perform_async(conversation_id)

        expect(WebMock).to have_requested(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
      end

      it "creates or updates conversation tag state" do
        expect {
          described_class.perform_async(conversation_id)
        }.to change(HelpScoutConversationTagState, :count).by(1)

        state = HelpScoutConversationTagState.find_by(conversation_id: conversation_id)
        expect(state.last_run_status).to eq("ok")
        expect(state.last_applied_priority_tag).to include("priority")
      end

      it "marks webhook delivery as processed" do
        described_class.perform_async(conversation_id, delivery.id)

        delivery.reload
        expect(delivery.status).to eq("processed")
      end

      it "logs successful classification" do
        allow(Rails.logger).to receive(:info)
        expect(Rails.logger).to receive(:info).with(/\[HelpScoutCategorizeConversationJob\] Successfully classified.*priority=/).at_least(:once)

        described_class.perform_async(conversation_id)
      end

      it "preserves existing enhancer tags that LLM wants to keep" do
        classification_with_preservation = {
          priority_tag: "priority 5 incorporation pre-sales",
          enhancer_tags_to_add: ["priority enhancer time sensitive"],
          enhancer_tags_to_remove: [],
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

        described_class.perform_async(conversation_id)

        expect(WebMock).to have_requested(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
      end

      it "removes enhancer tags that LLM wants removed" do
        classification_with_removal = {
          priority_tag: "priority 5 incorporation pre-sales",
          enhancer_tags_to_add: [],
          enhancer_tags_to_remove: ["priority enhancer customer worried"],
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

        described_class.perform_async(conversation_id)

        expect(WebMock).to have_requested(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
      end
    end

    context "with idempotency check" do
      before do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/#{conversation_id}?embed=threads")
          .to_return(status: 200, body: conversation_response.to_json)
      end

      it "skips processing when activity is not newer than last run" do
        HelpScoutConversationTagState.create!(
          conversation_id: conversation_id,
          last_processed_activity_at: Time.current,
          last_run_status: :ok
        )

        expect_any_instance_of(HelpScout::ConversationClassifier).not_to receive(:classify)

        described_class.perform_async(conversation_id)
      end

      it "records skipped status when idempotency check fails" do
        HelpScoutConversationTagState.create!(
          conversation_id: conversation_id,
          last_processed_activity_at: Time.current,
          last_run_status: :ok
        )

        described_class.perform_async(conversation_id)

        state = HelpScoutConversationTagState.find_by(conversation_id: conversation_id)
        expect(state.last_run_status).to eq("skipped")
      end

      it "marks delivery as skipped (not processed) when idempotency check fails" do
        HelpScoutConversationTagState.create!(
          conversation_id: conversation_id,
          last_processed_activity_at: Time.current,
          last_run_status: :ok
        )

        described_class.perform_async(conversation_id, delivery.id)

        delivery.reload
        expect(delivery.status).to eq("skipped")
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

        described_class.perform_async(conversation_id)
      end
    end

    context "with dry run mode" do
      before do
        stub_const("ENV", ENV.to_hash.merge(
          "HELPSCOUT_APP_ID" => "test_client_id",
          "HELPSCOUT_APP_SECRET" => "test_client_secret",
          "HELPSCOUT_TAGGER_ENABLED" => "true",
          "HELPSCOUT_TAGGER_DRY_RUN" => "true"
        ))

        stub_request(:get, "https://api.helpscout.net/v2/conversations/#{conversation_id}?embed=threads")
          .to_return(status: 200, body: conversation_response.to_json)

        allow_any_instance_of(HelpScout::ConversationClassifier)
          .to receive(:classify)
          .and_return(classification_result)
      end

      it "does not update tags via API" do
        described_class.perform_async(conversation_id)

        expect(WebMock).not_to have_requested(:put, /tags/)
      end

      it "logs what would have been updated" do
        allow(Rails.logger).to receive(:info)
        expect(Rails.logger).to receive(:info).with(/\[HelpScout::ConversationTagger\] DRY RUN/).at_least(:once)

        described_class.perform_async(conversation_id)
      end
    end

    context "with tagger disabled" do
      before do
        stub_const("ENV", ENV.to_hash.merge(
          "HELPSCOUT_APP_ID" => "test_client_id",
          "HELPSCOUT_APP_SECRET" => "test_client_secret",
          "HELPSCOUT_TAGGER_ENABLED" => "false"
        ))
      end

      it "skips processing entirely" do
        expect_any_instance_of(HelpScout::ApiClient).not_to receive(:get_conversation)

        described_class.perform_async(conversation_id)
      end

      it "logs that tagger is disabled" do
        allow(Rails.logger).to receive(:info)
        expect(Rails.logger).to receive(:info).with(/\[HelpScoutCategorizeConversationJob\] Tagger disabled/).at_least(:once)

        described_class.perform_async(conversation_id)
      end

      it "marks delivery as skipped when tagger is disabled" do
        described_class.perform_async(conversation_id, delivery.id)

        delivery.reload
        expect(delivery.status).to eq("skipped")
      end
    end
  end

  describe "retry behavior" do
    before do
      Sidekiq::Testing.fake!

      stub_request(:get, "https://api.helpscout.net/v2/conversations/#{conversation_id}?embed=threads")
        .to_return(status: 200, body: conversation_response.to_json)

      allow_any_instance_of(HelpScout::ConversationClassifier)
        .to receive(:classify)
        .and_return(classification_result)
    end

    describe "sidekiq_retry_in" do
      it "uses retry_after for rate limit errors" do
        error = HelpScout::RateLimitError.new("Rate limited", retry_after: 45)
        retry_in = described_class.sidekiq_retry_in_block.call(1, error, nil)
        expect(retry_in).to eq(45)
      end

      it "falls back to polynomial backoff when retry_after is nil" do
        error = HelpScout::RateLimitError.new("Rate limited", retry_after: nil)
        retry_in = described_class.sidekiq_retry_in_block.call(2, error, nil)
        # (2**4) + rand(30) = 16 + 0..29
        expect(retry_in).to be_between(16, 45)
      end

      it "uses polynomial backoff for server errors" do
        error = HelpScout::ServerError.new("503 Service Unavailable")
        retry_in = described_class.sidekiq_retry_in_block.call(2, error, nil)
        # (2**4) + rand(30) + 2 = 18 + 0..29
        expect(retry_in).to be_between(18, 47)
      end

      it "uses polynomial backoff for network errors" do
        error = HelpScout::NetworkError.new("Connection failed")
        retry_in = described_class.sidekiq_retry_in_block.call(1, error, nil)
        # (1**4) + rand(30) + 2 = 3 + 0..29
        expect(retry_in).to be_between(3, 32)
      end

      it "uses polynomial backoff for LLM errors" do
        error = Ai::Agents::OpenAiChatAgent::AgentError.new("Timeout")
        retry_in = described_class.sidekiq_retry_in_block.call(1, error, nil)
        expect(retry_in).to be_between(3, 32)
      end

      it "returns :kill for unknown errors" do
        error = StandardError.new("Unknown error")
        retry_in = described_class.sidekiq_retry_in_block.call(1, error, nil)
        expect(retry_in).to eq(:kill)
      end
    end

    context "with rate limiting (429)" do
      it "raises RateLimitError for Sidekiq to retry" do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
          .to_return(status: 429, headers: { "X-RateLimit-Retry-After" => "1" })

        expect {
          described_class.new.perform(conversation_id, delivery.id)
        }.to raise_error(HelpScout::RateLimitError)

        # Delivery should not be marked failed - Sidekiq will retry
        delivery.reload
        expect(delivery.status).to eq("enqueued")
      end
    end

    context "with server errors (5xx)" do
      it "raises ServerError for Sidekiq to retry" do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
          .to_return(status: 503, body: "")

        expect {
          described_class.new.perform(conversation_id)
        }.to raise_error(HelpScout::ServerError)
      end

      it "does not mark delivery as failed during retries" do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/#{conversation_id}/tags")
          .to_return(status: 503, body: "")

        expect {
          described_class.new.perform(conversation_id, delivery.id)
        }.to raise_error(HelpScout::ServerError)

        # Delivery should not be marked failed - Sidekiq will retry
        delivery.reload
        expect(delivery.status).to eq("enqueued")
      end
    end

    context "with network errors" do
      it "raises NetworkError for Sidekiq to retry" do
        allow_any_instance_of(HelpScout::ApiClient).to receive(:update_tags)
          .and_raise(HelpScout::NetworkError, "Connection failed")

        expect {
          described_class.new.perform(conversation_id)
        }.to raise_error(HelpScout::NetworkError)
      end
    end

    context "with LLM errors" do
      it "raises AgentError for Sidekiq to retry" do
        allow_any_instance_of(HelpScout::ConversationClassifier).to receive(:classify)
          .and_raise(Ai::Agents::OpenAiChatAgent::AgentError, "Timeout")

        expect {
          described_class.new.perform(conversation_id)
        }.to raise_error(Ai::Agents::OpenAiChatAgent::AgentError)
      end
    end
  end

  describe "discard behavior" do
    context "with 404 Not Found" do
      before do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/#{conversation_id}?embed=threads")
          .to_return(status: 404, body: "")
        stub_request(:get, "https://api.helpscout.net/v2/conversations/#{conversation_id}")
          .to_return(status: 404, body: "")
      end

      it "discards the job and records failure" do
        expect {
          described_class.perform_async(conversation_id)
        }.to change(HelpScoutConversationTagState, :count).by(1)

        state = HelpScoutConversationTagState.find_by(conversation_id: conversation_id)
        expect(state.last_run_status).to eq("failed")
        expect(state.last_error_code).to eq("not_found")
      end

      it "logs the discard" do
        allow(Rails.logger).to receive(:info)
        expect(Rails.logger).to receive(:info).with(/\[HelpScoutCategorizeConversationJob\] Conversation not found.*discarding/).at_least(:once)

        described_class.perform_async(conversation_id)
      end

      it "marks delivery as skipped for deleted/merged conversations" do
        described_class.perform_async(conversation_id, delivery.id)

        delivery.reload
        expect(delivery.status).to eq("skipped")
      end
    end

    context "with 403 Access Denied" do
      before do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/#{conversation_id}?embed=threads")
          .to_return(status: 403, body: { message: "API disabled" }.to_json)
      end

      it "discards the job and records failure" do
        expect {
          described_class.perform_async(conversation_id)
        }.to change(HelpScoutConversationTagState, :count).by(1)

        state = HelpScoutConversationTagState.find_by(conversation_id: conversation_id)
        expect(state.last_run_status).to eq("failed")
        expect(state.last_error_code).to eq("access_denied")
      end

      it "marks delivery as failed for access denied errors" do
        described_class.perform_async(conversation_id, delivery.id)

        delivery.reload
        expect(delivery.status).to eq("failed")
      end
    end

    context "with unexpected errors" do
      before do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/#{conversation_id}?embed=threads")
          .to_return(status: 200, body: {
            id: conversation_id,
            tags: [],
            _embedded: { threads: [{ createdAt: Time.current.iso8601 }] }
          }.to_json)

        allow_any_instance_of(HelpScout::ConversationClassifier).to receive(:classify)
          .and_raise(JSON::ParserError, "unexpected token")
      end

      it "marks delivery as failed for unexpected errors" do
        expect {
          described_class.new.perform(conversation_id, delivery.id)
        }.to raise_error(JSON::ParserError)

        delivery.reload
        expect(delivery.status).to eq("failed")
      end

      it "records the error in tag state" do
        expect {
          described_class.new.perform(conversation_id, delivery.id)
        }.to raise_error(JSON::ParserError)

        state = HelpScoutConversationTagState.find_by(conversation_id: conversation_id)
        expect(state.last_run_status).to eq("failed")
        expect(state.last_error_code).to eq("JSON::ParserError")
      end
    end
  end

  describe "sidekiq configuration" do
    it "uses default queue" do
      expect(described_class.get_sidekiq_options["queue"]).to eq(:default)
    end

    it "allows 5 retries" do
      expect(described_class.get_sidekiq_options["retry"]).to eq(5)
    end

    it "defines MAX_RETRIES constant" do
      expect(described_class::MAX_RETRIES).to eq(5)
    end
  end

  describe "job enqueuing" do
    before do
      Sidekiq::Testing.fake!
    end

    it "can be enqueued with conversation_id only" do
      expect {
        described_class.perform_async(conversation_id)
      }.to change(described_class.jobs, :size).by(1)

      job = described_class.jobs.last
      expect(job["args"]).to eq([conversation_id])
    end

    it "can be enqueued with conversation_id and delivery_id" do
      expect {
        described_class.perform_async(conversation_id, delivery.id)
      }.to change(described_class.jobs, :size).by(1)

      job = described_class.jobs.last
      expect(job["args"]).to eq([conversation_id, delivery.id])
    end
  end

  describe "sidekiq_retries_exhausted" do
    it "records failure and marks delivery as failed when retries exhausted" do
      job = { "args" => [conversation_id, delivery.id] }
      error = HelpScout::ServerError.new("503 Service Unavailable")

      described_class.sidekiq_retries_exhausted_block.call(job, error)

      state = HelpScoutConversationTagState.find_by(conversation_id: conversation_id)
      expect(state.last_run_status).to eq("failed")
      expect(state.last_error_code).to eq("server_error_exhausted")

      delivery.reload
      expect(delivery.status).to eq("failed")
    end

    it "handles nil delivery_id gracefully" do
      job = { "args" => [conversation_id, nil] }
      error = HelpScout::NetworkError.new("Connection failed")

      expect {
        described_class.sidekiq_retries_exhausted_block.call(job, error)
      }.not_to raise_error

      state = HelpScoutConversationTagState.find_by(conversation_id: conversation_id)
      expect(state.last_error_code).to eq("network_error_exhausted")
    end
  end
end
