# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScoutConversationTagState, type: :model do
  describe "validations" do
    it "requires conversation_id" do
      state = described_class.new(conversation_id: nil)
      expect(state).not_to be_valid
      expect(state.errors[:conversation_id]).to include("can't be blank")
    end

    it "enforces uniqueness on conversation_id" do
      described_class.create!(conversation_id: 12345)
      duplicate = described_class.new(conversation_id: 12345)

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:conversation_id]).to include("has already been taken")
    end

    it "is valid with required attributes" do
      state = described_class.new(conversation_id: 12345)
      expect(state).to be_valid
    end
  end

  describe "enum :last_run_status" do
    it "has ok, skipped, and failed statuses" do
      expect(described_class.last_run_statuses).to eq({
        "ok" => 0,
        "skipped" => 1,
        "failed" => 2
      })
    end

    it "defaults to ok" do
      state = described_class.new(conversation_id: 12345)
      expect(state.last_run_status).to eq("ok")
    end
  end

  describe "scopes" do
    describe ".for_conversation" do
      it "returns the state for a specific conversation" do
        state = described_class.create!(conversation_id: 12345)
        expect(described_class.for_conversation(12345)).to eq(state)
      end

      it "returns nil for non-existent conversation" do
        # for_conversation is a class method that calls find_by
        expect(described_class.for_conversation(99999)).to be_nil
      end
    end

    describe ".recently_failed" do
      it "returns failed states ordered by last_error_at desc" do
        older_failed = described_class.create!(
          conversation_id: 1,
          last_run_status: :failed,
          last_error_at: 2.hours.ago
        )
        newer_failed = described_class.create!(
          conversation_id: 2,
          last_run_status: :failed,
          last_error_at: 1.hour.ago
        )
        described_class.create!(
          conversation_id: 3,
          last_run_status: :ok
        )

        results = described_class.recently_failed
        expect(results).to eq([newer_failed, older_failed])
      end
    end
  end

  describe "#should_process?" do
    subject(:state) { described_class.new(conversation_id: 12345) }

    context "when never processed before" do
      it "returns true regardless of activity_at" do
        expect(state.should_process?(Time.current)).to be true
        expect(state.should_process?(1.day.ago)).to be true
      end
    end

    context "when previously processed" do
      before do
        state.last_processed_activity_at = 1.hour.ago
      end

      it "returns true when activity is newer" do
        expect(state.should_process?(Time.current)).to be true
      end

      it "returns false when activity is older" do
        expect(state.should_process?(2.hours.ago)).to be false
      end

      it "returns false when activity is at same time" do
        expect(state.should_process?(state.last_processed_activity_at)).to be false
      end

      it "returns false when activity_at is nil" do
        expect(state.should_process?(nil)).to be false
      end
    end
  end

  describe "#record_success!" do
    subject(:state) { described_class.create!(conversation_id: 12345) }

    let(:latest_activity_at) { Time.current }
    let(:priority_tag) { "priority 5 incorporation pre-sales" }
    let(:enhancer_tags) { ["priority enhancer time sensitive"] }

    it "updates all relevant fields" do
      state.record_success!(
        latest_activity_at: latest_activity_at,
        priority_tag: priority_tag,
        enhancer_tags: enhancer_tags
      )

      state.reload
      expect(state.last_processed_activity_at).to be_within(1.second).of(latest_activity_at)
      expect(state.last_applied_priority_tag).to eq(priority_tag)
      expect(state.last_applied_enhancer_tags).to eq(enhancer_tags)
      expect(state.last_run_status).to eq("ok")
      expect(state.last_error_code).to be_nil
      expect(state.last_error_at).to be_nil
    end

    it "clears previous error state" do
      state.update!(
        last_run_status: :failed,
        last_error_code: "previous_error",
        last_error_at: 1.hour.ago
      )

      state.record_success!(
        latest_activity_at: latest_activity_at,
        priority_tag: priority_tag,
        enhancer_tags: enhancer_tags
      )

      state.reload
      expect(state.last_run_status).to eq("ok")
      expect(state.last_error_code).to be_nil
      expect(state.last_error_at).to be_nil
    end

    it "handles nil enhancer_tags" do
      state.record_success!(
        latest_activity_at: latest_activity_at,
        priority_tag: priority_tag,
        enhancer_tags: nil
      )

      state.reload
      expect(state.last_applied_enhancer_tags).to eq([])
    end
  end

  describe "#record_skipped!" do
    subject(:state) { described_class.create!(conversation_id: 12345) }

    it "sets status to skipped" do
      state.record_skipped!

      state.reload
      expect(state.last_run_status).to eq("skipped")
    end

    it "preserves other fields" do
      state.update!(
        last_processed_activity_at: 1.hour.ago,
        last_applied_priority_tag: "priority 8 general"
      )

      state.record_skipped!

      state.reload
      expect(state.last_processed_activity_at).to be_present
      expect(state.last_applied_priority_tag).to eq("priority 8 general")
    end
  end

  describe "#record_failure!" do
    subject(:state) { described_class.create!(conversation_id: 12345) }

    it "sets status to failed with error info" do
      error_time = Time.current

      state.record_failure!(error_code: "api_error", error_at: error_time)

      state.reload
      expect(state.last_run_status).to eq("failed")
      expect(state.last_error_code).to eq("api_error")
      expect(state.last_error_at).to be_within(1.second).of(error_time)
    end

    it "defaults error_at to current time" do
      before_time = Time.current
      state.record_failure!(error_code: "test_error")
      after_time = Time.current

      state.reload
      expect(state.last_error_at).to be >= before_time
      expect(state.last_error_at).to be <= after_time
    end

    it "preserves last_processed_activity_at" do
      previous_activity = 1.hour.ago
      state.update!(last_processed_activity_at: previous_activity)

      state.record_failure!(error_code: "test_error")

      state.reload
      expect(state.last_processed_activity_at).to be_within(1.second).of(previous_activity)
    end
  end
end
