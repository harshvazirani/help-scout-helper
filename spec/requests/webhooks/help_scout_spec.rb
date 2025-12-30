# frozen_string_literal: true

require "rails_helper"
require "sidekiq/testing"

RSpec.describe "Webhooks::HelpScout", type: :request do
  let(:secret) { "test_webhook_secret_123" }
  let(:conversation_id) { 12345 }

  let(:payload) do
    {
      id: conversation_id,
      type: "email",
      status: "active",
      subject: "Test conversation",
      threads: []
    }.to_json
  end

  def compute_signature(body)
    digest = OpenSSL::HMAC.digest("SHA1", secret, body)
    Base64.strict_encode64(digest)
  end

  def webhook_headers(event:, signature:)
    {
      "CONTENT_TYPE" => "application/json",
      "HTTP_X_HELPSCOUT_EVENT" => event,
      "HTTP_X_HELPSCOUT_SIGNATURE" => signature
    }
  end

  before do
    Sidekiq::Testing.fake!
    HelpScoutCategorizeConversationJob.jobs.clear
    stub_const("ENV", ENV.to_hash.merge("HELPSCOUT_WEBHOOK_SECRET" => secret))
  end

  describe "POST /webhooks/help_scout" do
    context "with valid signature and supported event" do
      let(:event_name) { "convo.customer.reply.created" }
      let(:signature) { compute_signature(payload) }

      it "returns 204 No Content" do
        post "/webhooks/help_scout",
             params: payload,
             headers: webhook_headers(event: event_name, signature: signature)

        expect(response).to have_http_status(:no_content)
      end

      it "creates a webhook delivery record" do
        expect {
          post "/webhooks/help_scout",
               params: payload,
               headers: webhook_headers(event: event_name, signature: signature)
        }.to change(HelpScoutWebhookDelivery, :count).by(1)
      end

      it "records correct delivery metadata" do
        post "/webhooks/help_scout",
             params: payload,
             headers: webhook_headers(event: event_name, signature: signature)

        delivery = HelpScoutWebhookDelivery.last
        expect(delivery.conversation_id).to eq(conversation_id)
        expect(delivery.event_name).to eq(event_name)
        expect(delivery.status).to eq("enqueued")
      end
    end

    context "with different supported events" do
      %w[
        convo.created
        convo.customer.reply.created
        convo.note.created
      ].each do |event|
        it "returns 204 for #{event}" do
          signature = compute_signature(payload)

          post "/webhooks/help_scout",
               params: payload,
               headers: webhook_headers(event: event, signature: signature)

          expect(response).to have_http_status(:no_content)
          expect(HelpScoutWebhookDelivery.last.status).to eq("enqueued")
        end
      end
    end

    context "with unsupported events" do
      %w[
        convo.assigned
        convo.status
        convo.tags
        customer.created
      ].each do |event|
        it "returns 204 for #{event} but marks as skipped" do
          signature = compute_signature(payload)

          post "/webhooks/help_scout",
               params: payload,
               headers: webhook_headers(event: event, signature: signature)

          # Returns success to Help Scout (don't retry unsupported events)
          expect(response).to have_http_status(:no_content)
          expect(HelpScoutWebhookDelivery.last.status).to eq("skipped")
        end
      end
    end

    context "with invalid signature" do
      it "returns 401 Unauthorized" do
        post "/webhooks/help_scout",
             params: payload,
             headers: webhook_headers(event: "convo.created", signature: "invalid_signature")

        expect(response).to have_http_status(:unauthorized)
      end

      it "does not create a delivery record" do
        expect {
          post "/webhooks/help_scout",
               params: payload,
               headers: webhook_headers(event: "convo.created", signature: "invalid_signature")
        }.not_to change(HelpScoutWebhookDelivery, :count)
      end

      it "returns 401 when signature header is missing" do
        post "/webhooks/help_scout",
             params: payload,
             headers: webhook_headers(event: "convo.created", signature: nil)

        expect(response).to have_http_status(:unauthorized)
      end

      it "logs security warning" do
        expect(Rails.logger).to receive(:warn).with(/Invalid Signature/)

        post "/webhooks/help_scout",
             params: payload,
             headers: webhook_headers(event: "convo.created", signature: "invalid_signature")
      end
    end

    context "with invalid payload" do
      let(:signature) { compute_signature("{ invalid json") }

      it "returns 400 for malformed JSON" do
        post "/webhooks/help_scout",
             params: "{ invalid json",
             headers: webhook_headers(event: "convo.created", signature: signature)

        expect(response).to have_http_status(:bad_request)
      end

      it "returns 400 when conversation_id is missing" do
        payload_without_id = { type: "email" }.to_json
        signature = compute_signature(payload_without_id)

        post "/webhooks/help_scout",
             params: payload_without_id,
             headers: webhook_headers(event: "convo.created", signature: signature)

        expect(response).to have_http_status(:bad_request)
      end
    end

    context "with non-ASCII content" do
      let(:unicode_payload) do
        {
          id: conversation_id,
          subject: "Question about 日本語 and émojis 🎉"
        }.to_json
      end

      it "handles unicode correctly" do
        signature = compute_signature(unicode_payload)

        post "/webhooks/help_scout",
             params: unicode_payload,
             headers: webhook_headers(event: "convo.created", signature: signature)

        expect(response).to have_http_status(:no_content)
        expect(HelpScoutWebhookDelivery.last.conversation_id).to eq(conversation_id)
      end
    end

    context "response timing" do
      it "responds quickly without blocking on processing" do
        signature = compute_signature(payload)

        # Response should be fast (no synchronous API calls)
        start_time = Time.current
        post "/webhooks/help_scout",
             params: payload,
             headers: webhook_headers(event: "convo.created", signature: signature)
        elapsed = Time.current - start_time

        expect(response).to have_http_status(:no_content)
        expect(elapsed).to be < 1.second
      end
    end

    context "Help Scout webhook contract" do
      # Help Scout requires 200-299 for success
      # 410 deactivates the webhook (never return this!)
      # Failed events retry up to 10 times

      it "never returns 410 Gone (would deactivate webhook)" do
        signature = compute_signature(payload)

        post "/webhooks/help_scout",
             params: payload,
             headers: webhook_headers(event: "convo.created", signature: signature)

        expect(response.status).not_to eq(410)
      end

      it "returns success for valid webhooks (200-299 range)" do
        signature = compute_signature(payload)

        post "/webhooks/help_scout",
             params: payload,
             headers: webhook_headers(event: "convo.created", signature: signature)

        expect(response.status).to be_between(200, 299)
      end
    end
  end
end
