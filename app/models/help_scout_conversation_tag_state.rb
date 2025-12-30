# frozen_string_literal: true

# Tracks the tagging state for each Help Scout conversation.
# Used for idempotency: skip re-processing if no new activity since last run.
#
# Columns:
#   conversation_id          - Help Scout conversation ID (unique)
#   last_processed_activity_at - Timestamp of latest thread activity when we last processed
#   last_applied_priority_tag  - Priority tag we last applied
#   last_applied_enhancer_tags - Array of enhancer tags we last applied
#   last_run_status            - Status of last processing attempt (ok, skipped, failed)
#   last_error_code            - Error code if last run failed
#   last_error_at              - Timestamp of last failure
class HelpScoutConversationTagState < ApplicationRecord
  # Run status enum
  # ok:      Successfully processed and updated tags
  # skipped: Skipped due to idempotency (no new activity)
  # failed:  Processing failed after retries
  enum :last_run_status, {
    ok: 0,
    skipped: 1,
    failed: 2
  }

  validates :conversation_id, presence: true, uniqueness: true

  # Returns a single record or nil (not a relation)
  def self.for_conversation(id)
    find_by(conversation_id: id)
  end
  scope :recently_failed, -> { where(last_run_status: :failed).order(last_error_at: :desc) }

  # Check if we should process this conversation based on activity timestamp.
  # Returns true if activity_at is newer than what we last processed.
  def should_process?(activity_at)
    return true if last_processed_activity_at.nil?
    return false if activity_at.nil?

    activity_at > last_processed_activity_at
  end

  # Record a successful processing run
  def record_success!(latest_activity_at:, priority_tag:, enhancer_tags:)
    update!(
      last_processed_activity_at: latest_activity_at,
      last_applied_priority_tag: priority_tag,
      last_applied_enhancer_tags: enhancer_tags || [],
      last_run_status: :ok,
      last_error_code: nil,
      last_error_at: nil
    )
  end

  # Record that processing was skipped (idempotency)
  def record_skipped!
    update!(last_run_status: :skipped)
  end

  # Record a failed processing attempt
  def record_failure!(error_code:, error_at: Time.current)
    update!(
      last_run_status: :failed,
      last_error_code: error_code,
      last_error_at: error_at
    )
  end
end
