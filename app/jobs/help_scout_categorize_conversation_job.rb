# frozen_string_literal: true

require_relative "../../lib/help_scout/error"

# Background job that classifies a Help Scout conversation and updates its tags.
# Delegates domain logic to HelpScout::ConversationTagger service.
#
# This job handles:
# - Error handling / retry logic with distinct error codes
# - Delivery state machine transitions
# - Feature flag checks
# - Logging
class HelpScoutCategorizeConversationJob
  include Sidekiq::Job
  include ::Logging
  include ::SentryCapture

  # Max retries for transient errors (rate limits, server errors, network errors, LLM errors)
  MAX_RETRIES = 5

  sidekiq_options retry: MAX_RETRIES, queue: :default

  # Custom retry delay using polynomial backoff.
  # Rate limit errors respect Help Scout's retry_after header.
  sidekiq_retry_in do |count, exception|
    case exception
    when HelpScout::RateLimitError
      exception.retry_after || (count**4) + rand(30)
    when HelpScout::ServerError, HelpScout::NetworkError, Ai::Agents::OpenAiChatAgent::AgentError
      (count**4) + rand(30) + 2
    else
      :kill # Don't retry unknown errors
    end
  end

  # Called when all retries are exhausted
  sidekiq_retries_exhausted do |job, exception|
    conversation_id = job["args"][0]
    delivery_id = job["args"][1]
    error_code = "#{exception.class.name.demodulize.underscore}_exhausted"

    Rails.logger.error("Retries exhausted for conversation #{conversation_id}: #{exception.class}")

    state = HelpScoutConversationTagState.find_or_initialize_by(conversation_id:)
    state.record_failure!(error_code:)

    if delivery_id
      delivery = HelpScoutWebhookDelivery.find_by(id: delivery_id)
      delivery&.fail! if delivery&.may_fail?
    end
  end

  def perform(conversation_id, delivery_id = nil)
    @conversation_id = conversation_id
    @delivery_id = delivery_id

    unless tagger_enabled?
      log_message(:info, "Tagger disabled, skipping", { conversation_id: })
      return transition_delivery(:skip)
    end

    result = HelpScout::ConversationTagger.new(conversation_id).call
    handle_result(result)
  rescue HelpScout::NotFoundError => e
    # Conversation deleted/merged - skip, don't retry
    log_message(:info, "Conversation not found, discarding", { conversation_id:, error: e.message })
    record_failure("not_found")
    transition_delivery(:skip)
  rescue HelpScout::AccessDeniedError => e
    # Permission issue - permanent failure, don't retry
    log_message(:error, "Access denied, discarding", { conversation_id:, error: e.message })
    record_failure("access_denied")
    transition_delivery(:fail)
  rescue HelpScout::RateLimitError, HelpScout::ServerError, HelpScout::NetworkError,
         Ai::Agents::OpenAiChatAgent::AgentError => e
    # Transient errors - let Sidekiq retry via sidekiq_retry_in
    log_message(:warn, "Transient error, will retry", { conversation_id:, error: e.class.name })
    raise
  rescue StandardError => e
    # Unexpected errors - log, capture, fail immediately
    log_message(:error, "Unexpected error: #{e.class} - #{e.message}", { conversation_id: })
    capture_exception(e, { conversation_id:, delivery_id: })
    record_failure(e.class.name)
    transition_delivery(:fail)
    raise
  end

  private

  attr_reader :conversation_id, :delivery_id

  def tagger_enabled?
    ENV.fetch("HELPSCOUT_TAGGER_ENABLED", "true") == "true"
  end

  def handle_result(result)
    case result.status
    when :skipped
      log_message(:info, "Skipping - #{result.reason}", { conversation_id: })
      transition_delivery(:skip)
    when :processed
      log_message(:info, "Successfully classified", {
        conversation_id:,
        priority: result.priority_tag,
        added: result.tags_added,
        removed: result.tags_removed
      })
      transition_delivery(:process)
    end
  end

  def record_failure(error_code)
    state = HelpScoutConversationTagState.find_or_initialize_by(conversation_id:)
    state.record_failure!(error_code:)
  end

  def transition_delivery(event)
    return unless delivery_id
    delivery = HelpScoutWebhookDelivery.find_by(id: delivery_id)
    delivery&.public_send("#{event}!") if delivery&.public_send("may_#{event}?")
  end
end
