# frozen_string_literal: true

module HelpScout
  module TagConstants
    extend self

    # Immutable value objects for tag definitions (Ruby 3.2+)
    PriorityTag = Data.define(:name, :description)
    EnhancerTag = Data.define(:name, :description, :severity)

    # Priority tags (ordered by urgency: 1 = most urgent, 12 = least urgent)
    PRIORITY_TAG_DEFINITIONS = [
      PriorityTag.new(
        name: "priority 1 current / impending legal crisis",
        description: "Active legal emergency (missed filing, legal threat, compliance deadline breached)"
      ),
      PriorityTag.new(
        name: "priority 2 current / impending poor experience",
        description: "Customer having/about to have a bad experience with Clerky (delays, errors, unmet expectations causing frustration or concern)"
      ),
      PriorityTag.new(
        name: "priority 3 gating incorporation",
        description: "Something blocks completing their incorporation"
      ),
      PriorityTag.new(
        name: "priority 4 attorney pre-sales",
        description: "Attorney asking questions before their client incorporates"
      ),
      PriorityTag.new(
        name: "priority 5 incorporation pre-sales",
        description: "Customer asking about incorporation before starting (DEFAULT for NEW CUSTOMERS in MOST CASES)"
      ),
      PriorityTag.new(
        name: "priority 6 gating general document set",
        description: "Something blocks completing non-incorporation documents"
      ),
      PriorityTag.new(
        name: "priority 7 existing corporation pre-sales",
        description: "Existing corp customer asking about other Clerky services"
      ),
      PriorityTag.new(
        name: "priority 8 general",
        description: "General support, no crisis/gating/pre-sales angle (includes routine status checks and resolved concerns). This is the DEFAULT in case NO OTHER CLASSIFICATION APPLIES."
      ),
      PriorityTag.new(
        name: "priority 9 courtesy mistake/change assistance",
        description: "Helping fix a minor mistake or clarify perceived issues (customer thought there was a problem but it's resolved)"
      ),
      PriorityTag.new(
        name: "priority 10 poor fit pre-sales",
        description: "Clerky absolutely CANNOT serve this business (not just if they say they want something that Clerky's products don't support)."
      ),
      PriorityTag.new(
        name: "priority 11 courtesy assistance",
        description: "Low-priority courtesy help (optional assistance after all main needs are satisfied)"
      ),
      PriorityTag.new(
        name: "priority 12 least urgent",
        description: "Lowest priority"
      )
    ].freeze

    # Enhancer tags with severity (:red = high, :yellow = medium)
    ENHANCER_TAG_DEFINITIONS = [
      # RED - High severity
      EnhancerTag.new(
        name: "priority enhancer time sensitive",
        description: "Explicit deadline mentioned (investor close, launch date, filing deadline). Evaluate against the reference time provided.",
        severity: :red
      ),
      EnhancerTag.new(
        name: "priority enhancer customer worried",
        description: "Anxiety, panic, fear of consequences, repeated follow-ups, distress visible in message.",
        severity: :red
      ),
      EnhancerTag.new(
        name: "priority enhancer vip",
        description: "ONLY if message explicitly mentions VIP status or known VIP indicators. Default is NO.",
        severity: :red
      ),
      EnhancerTag.new(
        name: "priority enhancer attorney involved",
        description: "Attorney is in-thread or explicitly advising the customer.",
        severity: :red
      ),
      EnhancerTag.new(
        name: "priority enhancer super quick",
        description: "Obvious one-liner answer, simple status check, or quick pointer. No complexity.",
        severity: :red
      ),
      # YELLOW - Medium severity
      EnhancerTag.new(
        name: "priority enhancer accelerator on thread",
        description: "Someone from Y Combinator, Techstars, or other accelerator is copied/involved.",
        severity: :yellow
      ),
      EnhancerTag.new(
        name: "priority enhancer multiple emails",
        description: "Customer has sent multiple emails (computed automatically, do not output).",
        severity: :yellow
      ),
      EnhancerTag.new(
        name: "priority enhancer canned response",
        description: "Standard FAQ answer applies directly, no nuance needed.",
        severity: :yellow
      ),
      EnhancerTag.new(
        name: "priority enhancer request info",
        description: "Cannot proceed without missing info from customer (jurisdiction, entity type, etc.).",
        severity: :yellow
      ),
      EnhancerTag.new(
        name: "priority enhancer 1+ day old",
        description: "Ticket is over 1 day old (computed automatically, do not output).",
        severity: :yellow
      )
    ].freeze

    # Derived tag name lists
    PRIORITY_TAGS = PRIORITY_TAG_DEFINITIONS.map(&:name).freeze
    ENHANCER_TAGS = ENHANCER_TAG_DEFINITIONS.map(&:name).freeze
    MANAGED_TAGS = (PRIORITY_TAGS + ENHANCER_TAGS).freeze

    # Default fallback priority when LLM fails or returns invalid output
    DEFAULT_PRIORITY_TAG = "priority 8 general"

    # Deterministic enhancers (computed from thread metadata, not LLM)
    DETERMINISTIC_ENHANCERS = [
      "priority enhancer 1+ day old",
      "priority enhancer multiple emails"
    ].freeze

    def priority_tag?(tag)
      tag_in_list?(tag, PRIORITY_TAGS)
    end

    def enhancer_tag?(tag)
      tag_in_list?(tag, ENHANCER_TAGS)
    end

    def managed_tag?(tag)
      tag_in_list?(tag, PRIORITY_TAGS + ENHANCER_TAGS)
    end

    def tag_in_list?(tag, list)
      normalized = normalize_tag(tag)
      list.any? { |t| normalize_tag(t) == normalized }
    end

    def find_in_list(tag, list)
      normalized = normalize_tag(tag)
      list.find { |t| normalize_tag(t) == normalized }
    end

    def canonical_priority_tag(tag)
      find_in_list(tag, PRIORITY_TAGS)
    end

    def canonical_enhancer_tag(tag)
      find_in_list(tag, ENHANCER_TAGS)
    end

    def canonical_tag(tag)
      find_in_list(tag, PRIORITY_TAGS + ENHANCER_TAGS)
    end

    # Normalize tag for comparison (lowercase, strip whitespace, remove unicode dashes)
    def normalize_tag(tag)
      tag.to_s
         .tr("—", " ") # guard against historical em/en dash variants
         .tr("-", " ")
         .downcase
         .gsub(/\s+/, " ")
         .strip
    end

    def tags_equal?(tag1, tag2)
      return true if tag1.blank? && tag2.blank?
      return false if tag1.blank? || tag2.blank?

      normalize_tag(tag1) == normalize_tag(tag2)
    end

    # Extract priority number from a priority tag (e.g., "priority 1 ..." => 1)
    def priority_number(tag)
      return nil unless priority_tag?(tag)

      match = tag.match(/priority\s+(\d+)/i)
      match ? match[1].to_i : nil
    end

    # Format priority tags as numbered list with descriptions for prompts
    def formatted_priority_tags
      PRIORITY_TAG_DEFINITIONS.map.with_index(1) do |tag, idx|
        "#{idx}. **#{tag.name}**: #{tag.description}"
      end.join("\n")
    end

    # Format enhancer tags as bullet list with descriptions for prompts (excludes deterministic ones)
    def formatted_enhancer_tags
      ENHANCER_TAG_DEFINITIONS
        .reject { |tag| DETERMINISTIC_ENHANCERS.include?(tag.name) }
        .group_by(&:severity)
        .sort_by { |severity, _| severity == :red ? 0 : 1 }
        .flat_map do |severity, tags|
        header = severity == :red ? "**RED enhancers (high severity):**" : "**YELLOW enhancers (medium severity):**"
        [header] + tags.map { |tag| "- `#{tag.name}`: #{tag.description}" }
      end
        .join("\n")
    end
  end
end