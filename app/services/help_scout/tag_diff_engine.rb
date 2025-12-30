# frozen_string_literal: true

module HelpScout
  class TagDiffEngine
    include TagConstants
    include ::Logging

    def compute(conversation, desired_priority_tag, desired_enhancers)
      priority_tag = canonical_priority_tag(desired_priority_tag).presence || DEFAULT_PRIORITY_TAG.tap do
        log_message(:warn, "Invalid/missing priority tag: #{desired_priority_tag.inspect}, using default")
      end

      llm_enhancers = Array(desired_enhancers).filter_map { |t| canonical_llm_enhancer_tag(t.to_s) }
      enhancer_tags = (llm_enhancers + deterministic_enhancers(conversation)).compact.uniq

      current_tags = conversation.tags
      unmanaged_preserved = current_tags.reject { |t| managed_tag?(t) }
      current_managed = current_tags.select { |t| managed_tag?(t) }

      final_managed = [priority_tag, *enhancer_tags].uniq
      final_tags = (unmanaged_preserved + final_managed).uniq

      priority_changed = !tags_equal?(detect_current_priority(current_tags), priority_tag)

      {
        final_tags:,
        unmanaged_preserved:,
        priority_changed:,
        added: final_managed - current_managed,
        removed: current_managed - final_managed
      }
    end

    private

    def deterministic_enhancers(conversation)
      [
        (ENHANCER_1_DAY_OLD if conversation.customer_waiting_since&.before?(24.hours.ago)),
        (ENHANCER_MULTIPLE_EMAILS if conversation.unreplied_customer_messages("email") >= 2)
      ]
    end

    def detect_current_priority(tags)
      tags.select { |t| priority_tag?(t) }
          .min_by { |t| priority_number(t) || 999 }
        &.then { |t| canonical_priority_tag(t) }
    end
  end
end
