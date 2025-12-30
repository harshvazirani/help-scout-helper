# frozen_string_literal: true

# Represents a single webhook event received from Help Scout for auditing/debugging,
# storing metadata about the event without sensitive content.
class HelpScoutWebhookDelivery < ApplicationRecord
  include AASM

  enum :status, {
    received: 0, # Initial state when webhook arrives
    enqueued: 1, # Background job has been queued for processing
    processed: 2, # Successfully processed (tags updated)
    skipped: 3, # Skipped due to filtering or idempotency (e.g., unsupported event)
    failed: 4 # Processing failed after retries
  }

  validates :conversation_id, presence: true
  validates :event_name, presence: true
  validates :received_at, presence: true

  scope :for_conversation, ->(id) { where(conversation_id: id) }
  scope :recent, ->(limit = 10) { order(received_at: :desc).limit(limit) }

  aasm column: :status, enum: true do
    state :received, initial: true
    state :enqueued
    state :processed
    state :skipped
    state :failed

    event :enqueue do
      transitions from: :received, to: :enqueued
    end

    event :process do
      transitions from: :enqueued, to: :processed
    end

    event :skip do
      transitions from: [:received, :enqueued], to: :skipped
    end

    event :fail do
      transitions from: :enqueued, to: :failed
    end
  end
end
