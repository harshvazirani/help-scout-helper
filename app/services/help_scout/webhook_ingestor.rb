# frozen_string_literal: true

module HelpScout
  # Ingests Help Scout webhook deliveries:
  # record delivery → filter events → enqueue job
  # All heavy lifting (API calls, LLM classification) happens in background job.
  # Signature verification is handled by the controller.
  class WebhookIngestor
    include ::Logging
    include ::Parsing
    include ::SentryCapture

    SUPPORTED_EVENTS = %w[
      convo.created
      convo.customer.reply.created
      convo.note.created
    ].to_set.freeze

    def initialize(raw_body, event_name)
      @raw_body = raw_body
      @event_name = event_name
      @received_at = Time.current
    end

    def call
      return { success: false, reason: :invalid_payload } if raw_body.blank?

      conversation_id = standardize_json(raw_body)[:id]
      unless conversation_id.present?
        return { success: false, reason: :missing_conversation_id }
      end

      delivery = HelpScoutWebhookDelivery.create!(conversation_id:,
                                                  event_name:,
                                                  received_at:,
                                                  status: :received)
      process_delivery(delivery)
    rescue JSON::ParserError => e
      log_message(:error, "JSON parse error: #{e.message}")
      { success: false, reason: :invalid_json }
    rescue StandardError => e
      log_message(:error, "Unexpected error: #{e.class} - #{e.message}")
      capture_exception(e, event_name:, received_at:)
      { success: false, reason: :unexpected_error }
    end

    private

    attr_reader :raw_body, :event_name, :received_at

    def process_delivery(delivery)
      conversation_id = delivery.conversation_id
      if SUPPORTED_EVENTS.include?(delivery.event_name)
        delivery.enqueue!
        HelpScoutCategorizeConversationJob.perform_async(conversation_id, delivery.id)
        log_message(:info, "Enqueued job", conversation_id:, event_name:, delivery_id: delivery.id)
        { success: true, delivery:, reason: :enqueued }
      else
        delivery.skip!
        log_message(:info, "Skipped event", conversation_id:, event_name: delivery.event_name)
        { success: true, delivery:, reason: :unsupported_event }
      end
    end
  end
end
