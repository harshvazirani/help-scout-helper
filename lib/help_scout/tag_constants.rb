# frozen_string_literal: true

module HelpScout
  module TagConstants
    # Priority tags with descriptions (ordered by urgency: 1 = most urgent, 12 = least urgent)
    # Each entry: [tag_name, description]
    PRIORITY_TAG_DEFINITIONS = [
      ["priority 1 current / impending legal crisis", "Active legal emergency (missed filing, legal threat, compliance deadline breached)"],
      ["priority 2 current / impending poor experience", "Customer having/about to have a bad experience with Clerky (delays, errors, unmet expectations causing frustration or concern)"],
      ["priority 3 gating incorporation", "Something blocks completing their incorporation"],
      ["priority 4 attorney pre-sales", "Attorney asking questions before their client incorporates"],
      ["priority 5 incorporation pre-sales", "Customer asking about incorporation before starting (DEFAULT for new customers in most cases)"],
      ["priority 6 gating general document set", "Something blocks completing non-incorporation documents"],
      ["priority 7 existing corporation pre-sales", "Existing corp customer asking about other Clerky services"],
      ["priority 8 general", "General support, no crisis/gating/pre-sales angle (includes routine status checks and resolved concerns)"],
      ["priority 9 courtesy mistake/change assistance", "Helping fix a minor mistake or clarify perceived issues (customer thought there was a problem but it's resolved)"],
      ["priority 10 poor fit pre-sales", "Clerky absolutely CANNOT serve this business (not just if they say they want something that Clerky's products don't support)."],
      ["priority 11 courtesy assistance", "Low-priority courtesy help (optional assistance after all main needs are satisfied)"],
      ["priority 12 least urgent", "Lowest priority"]
    ].freeze

    # Priority tags list
    PRIORITY_TAGS = PRIORITY_TAG_DEFINITIONS.map(&:first).freeze

    # Enhancer tags with descriptions and severity
    # Each entry: [tag_name, description, severity (:red or :yellow)]
    ENHANCER_TAG_DEFINITIONS = [
      # RED - High severity
      ["priority enhancer time sensitive", "Explicit deadline mentioned (investor close, launch date, filing deadline). Evaluate against the reference time provided.", :red],
      ["priority enhancer customer worried", "Anxiety, panic, fear of consequences, repeated follow-ups, distress visible in message.", :red],
      ["priority enhancer vip", "ONLY if message explicitly mentions VIP status or known VIP indicators. Default is NO.", :red],
      ["priority enhancer attorney involved", "Attorney is in-thread or explicitly advising the customer.", :red],
      ["priority enhancer super quick", "Obvious one-liner answer, simple status check, or quick pointer. No complexity.", :red],
      # YELLOW - Medium severity
      ["priority enhancer accelerator on thread", "Someone from Y Combinator, Techstars, or other accelerator is copied/involved.", :yellow],
      ["priority enhancer multiple emails", "Customer has sent multiple emails (computed automatically, do not output).", :yellow],
      ["priority enhancer canned response", "Standard FAQ answer applies directly, no nuance needed.", :yellow],
      ["priority enhancer request info", "Cannot proceed without missing info from customer (jurisdiction, entity type, etc.).", :yellow],
      ["priority enhancer 1+ day old", "Ticket is over 1 day old (computed automatically, do not output).", :yellow]
    ].freeze

    # Enhancer tags list
    ENHANCER_TAGS = ENHANCER_TAG_DEFINITIONS.map(&:first).freeze

    # All tags managed by this service
    MANAGED_TAGS = (PRIORITY_TAGS + ENHANCER_TAGS).freeze

    # Default fallback priority when LLM fails or returns invalid output
    DEFAULT_PRIORITY_TAG = "priority 8 general"

    # Deterministic enhancers (computed from thread metadata, not LLM)
    DETERMINISTIC_ENHANCERS = [
      "priority enhancer 1+ day old",
      "priority enhancer multiple emails"
    ].freeze

    class << self
      # Check if a tag is a valid priority tag (case-insensitive)
      def priority_tag?(tag)
        normalized = normalize_tag(tag)
        PRIORITY_TAGS.any? { |t| normalize_tag(t) == normalized }
      end

      # Check if a tag is a valid enhancer tag (case-insensitive)
      def enhancer_tag?(tag)
        normalized = normalize_tag(tag)
        ENHANCER_TAGS.any? { |t| normalize_tag(t) == normalized }
      end

      # Check if a tag is managed by this service (case-insensitive)
      def managed_tag?(tag)
        priority_tag?(tag) || enhancer_tag?(tag)
      end

      # Get the canonical form of a priority tag (preserves original casing)
      def canonical_priority_tag(tag)
        normalized = normalize_tag(tag)
        PRIORITY_TAGS.find { |t| normalize_tag(t) == normalized }
      end

      # Get the canonical form of an enhancer tag (preserves original casing)
      def canonical_enhancer_tag(tag)
        normalized = normalize_tag(tag)
        ENHANCER_TAGS.find { |t| normalize_tag(t) == normalized }
      end

      # Get the canonical form of any managed tag
      def canonical_tag(tag)
        canonical_priority_tag(tag) || canonical_enhancer_tag(tag)
      end

      # Normalize tag for comparison (lowercase, strip whitespace, remove unicode dashes)
      def normalize_tag(tag)
        tag.to_s
          .tr("—", " ") # guard against historical em/en dash variants
          .tr("-", " ") # guard against historical em/en dash variants
          .downcase
          .gsub(/\s+/, " ")
          .strip
      end

      # Extract priority number from a priority tag (e.g., "priority 1 ..." => 1)
      def priority_number(tag)
        return nil unless priority_tag?(tag)

        match = tag.match(/priority\s+(\d+)/i)
        match ? match[1].to_i : nil
      end

      # Format priority tags as numbered list with descriptions for prompts
      def formatted_priority_tags
        PRIORITY_TAG_DEFINITIONS.map.with_index(1) do |(tag, description), idx|
          "#{idx}. **#{tag}**: #{description}"
        end.join("\n")
      end

      # Format enhancer tags as bullet list with descriptions for prompts (excludes deterministic ones)
      def formatted_enhancer_tags
        ENHANCER_TAG_DEFINITIONS
          .reject { |(tag, _, _)| DETERMINISTIC_ENHANCERS.include?(tag) }
          .group_by { |(_, _, severity)| severity }
          .sort_by { |severity, _| severity == :red ? 0 : 1 }
          .flat_map do |severity, tags|
            header = severity == :red ? "**RED enhancers (high severity):**" : "**YELLOW enhancers (medium severity):**"
            [header] + tags.map { |(tag, description, _)| "- `#{tag}`: #{description}" }
          end
          .join("\n")
      end
    end
  end
end

