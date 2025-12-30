# frozen_string_literal: true

require "rails_helper"
require "sidekiq/testing"

RSpec.describe HelpScout::WebhookIngestor do
  let(:conversation_id) { 12345 }
  let(:event_name) { "convo.customer.reply.created" }

  let(:payload) do
    {
      id: conversation_id,
      type: "email",
      status: "active",
      subject: "Test conversation"
    }.to_json
  end

  before do
    Sidekiq::Testing.fake!
    HelpScoutCategorizeConversationJob.jobs.clear
  end

  describe ".call" do
    context "with valid payload and supported event" do
      it "creates a webhook delivery record" do
        expect {
          described_class.new(payload, event_name).call
        }.to change(HelpScoutWebhookDelivery, :count).by(1)
      end

      it "returns success with enqueued reason" do
        result = described_class.new(payload, event_name).call

        expect(result[:success]).to be true
        expect(result[:reason]).to eq(:enqueued)
        expect(result[:delivery]).to be_persisted
      end

      it "marks the delivery as enqueued" do
        result = described_class.new(payload, event_name).call

        expect(result[:delivery].status).to eq("enqueued")
      end

      it "records the correct conversation_id and event_name" do
        result = described_class.new(payload, event_name).call

        delivery = result[:delivery]
        expect(delivery.conversation_id).to eq(conversation_id)
        expect(delivery.event_name).to eq(event_name)
      end

      it "enqueues HelpScoutCategorizeConversationJob with conversation_id and delivery_id" do
        expect {
          described_class.new(payload, event_name).call
        }.to change(HelpScoutCategorizeConversationJob.jobs, :size).by(1)

        job = HelpScoutCategorizeConversationJob.jobs.last
        expect(job["args"][0]).to eq(conversation_id)
        expect(job["args"][1]).to be_a(Integer)
      end
    end

    context "with supported conversation events" do
      %w[
        convo.created
        convo.customer.reply.created
        convo.note.created
      ].each do |supported_event|
        it "processes #{supported_event} event" do
          result = described_class.new(payload, supported_event).call

          expect(result[:success]).to be true
          expect(result[:reason]).to eq(:enqueued)
          expect(result[:delivery].status).to eq("enqueued")
        end
      end
    end

    context "with unsupported events" do
      %w[
        convo.assigned
        convo.status
        convo.tags
        customer.created
        customer.updated
      ].each do |unsupported_event|
        it "skips #{unsupported_event} event" do
          result = described_class.new(payload, unsupported_event).call

          expect(result[:success]).to be true
          expect(result[:reason]).to eq(:unsupported_event)
          expect(result[:delivery].status).to eq("skipped")
        end
      end

      it "does not enqueue HelpScoutCategorizeConversationJob for unsupported events" do
        expect {
          described_class.new(payload, "convo.assigned").call
        }.not_to change(HelpScoutCategorizeConversationJob.jobs, :size)
      end
    end

    context "with invalid payload" do
      it "returns failure for blank body" do
        result = described_class.new("", event_name).call

        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:invalid_payload)
      end

      it "returns failure for nil body" do
        result = described_class.new(nil, event_name).call

        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:invalid_payload)
      end

      it "returns failure for invalid JSON" do
        invalid_json = "{ not valid json"

        result = described_class.new(invalid_json, event_name).call

        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:invalid_json)
      end

      it "returns failure when conversation_id is missing" do
        payload_without_id = { type: "email", status: "active" }.to_json

        result = described_class.new(payload_without_id, event_name).call

        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:missing_conversation_id)
      end
    end

    context "with non-ASCII content" do
      it "handles unicode in payload correctly" do
        unicode_payload = {
          id: conversation_id,
          subject: "Question about 日本語 and émojis 🎉"
        }.to_json

        result = described_class.new(unicode_payload, event_name).call

        expect(result[:success]).to be true
        expect(result[:delivery].conversation_id).to eq(conversation_id)
      end
    end

    context "logging" do
      it "logs when event is skipped" do
        expect(Rails.logger).to receive(:info).with(/Skipped event.*conversation_id=#{conversation_id}/)

        described_class.new(payload, "convo.assigned").call
      end

      it "logs when job is enqueued" do
        allow(Rails.logger).to receive(:info)
        expect(Rails.logger).to receive(:info).with(/Enqueued job.*conversation_id=#{conversation_id}/)

        described_class.new(payload, event_name).call
      end
    end
  end

  describe "SUPPORTED_EVENTS" do
    it "includes relevant events" do
      expect(described_class::SUPPORTED_EVENTS.count).to eq(3)
      expect(described_class::SUPPORTED_EVENTS).to include("convo.created")
      expect(described_class::SUPPORTED_EVENTS).to include("convo.customer.reply.created")
      expect(described_class::SUPPORTED_EVENTS).to include("convo.note.created")
    end

    it "is frozen" do
      expect(described_class::SUPPORTED_EVENTS).to be_frozen
    end
  end
end
