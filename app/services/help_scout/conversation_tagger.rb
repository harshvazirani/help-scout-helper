# frozen_string_literal: true

module HelpScout
  # Orchestrates the conversation tagging workflow:
  # fetch conversation → classify → compute tag diff → apply tags
  #
  # This service encapsulates all domain logic, leaving the job to handle:
  # - Error handling / retry logic
  # - Delivery state machine transitions
  # - Feature flag checks
  # - Logging
  class ConversationTagger
    include ::Logging

    # Result object returned from #call
    # @attr status [Symbol] :processed or :skipped
    # @attr priority_tag [String, nil] the priority tag applied (if processed)
    # @attr tags_added [Integer] count of tags added
    # @attr tags_removed [Integer] count of tags removed
    # @attr reason [String, nil] reason for skipping (if skipped)
    Result = Struct.new(:status, :priority_tag, :tags_added, :tags_removed, :reason, keyword_init: true)

    def initialize(conversation_id)
      @conversation_id = conversation_id
      @conversation_obj = HelpScout::Conversations.new(conversation_id)
    end

    # Performs the tagging workflow.
    # Returns a Result struct with :status (:processed or :skipped) and details.
    # Raises HelpScout::* or Ai::Agents::* errors on failure.
    def call
      return skip_result("no_new_activity") unless should_process?

      classification = classify_conversation
      tag_changes = compute_tag_changes(classification)
      apply_tags(tag_changes)
      record_success(classification, tag_changes)

      Result.new(
        status: :processed,
        priority_tag: classification[:priority_tag],
        tags_added: tag_changes[:added].size,
        tags_removed: tag_changes[:removed].size
      )
    end

    private

    attr_reader :conversation_id, :conversation_obj

    def should_process?
      tag_state.should_process?(latest_activity_at)
    end

    def skip_result(reason)
      tag_state.record_skipped!
      Result.new(status: :skipped, reason: reason)
    end

    def classify_conversation
      HelpScout::ConversationClassifier.new.classify(conversation_obj.conversation, conversation_obj.customer)
    end

    def compute_tag_changes(classification)
      HelpScout::TagDiffEngine.new.compute(
        conversation_obj,
        classification[:priority_tag],
        classification[:enhancer_tags]
      )
    end

    def apply_tags(tag_changes)
      if dry_run?
        log_message(:info, "DRY RUN - would update tags: #{tag_changes[:final_tags].inspect}",
                    { conversation_id: })
        return
      end

      conversation_obj.update_tags!(tag_changes[:final_tags])
    end

    def record_success(classification, tag_changes)
      priority_tag = tag_changes[:final_tags].find { |t| HelpScout::TagConstants.priority_tag?(t) }
      enhancer_tags = tag_changes[:final_tags].select { |t| HelpScout::TagConstants.enhancer_tag?(t) }

      tag_state.record_success!(latest_activity_at:, priority_tag:, enhancer_tags:)
    end

    def tag_state
      @tag_state ||= HelpScoutConversationTagState.find_or_initialize_by(conversation_id:)
    end

    def latest_activity_at
      @latest_activity_at ||= conversation_obj.threads.filter_map do |thread|
        Time.parse(thread[:created_at]) if thread[:created_at].present?
      end.max
    end

    def dry_run?
      ENV.fetch("HELPSCOUT_TAGGER_DRY_RUN", "false") == "true"
    end
  end
end
