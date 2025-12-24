# frozen_string_literal: true

module HelpScout
  module TagConstants
    # Priority tags (exactly one required per conversation)
    # Ordered by urgency: 1 = most urgent, 12 = least urgent
    PRIORITY_TAGS = [
      "priority 1 current / impending legal crisis",
      "priority 2 current / impending poor experience",
      "priority 3 gating incorporation",
      "priority 4 attorney pre-sales",
      "priority 5 incorporation pre-sales",
      "priority 6 gating general document set",
      "priority 7 existing corporation pre-sales",
      "priority 8 general",
      "priority 9 courtesy mistake/change assistance",
      "priority 10 poor fit pre-sales",
      "priority 11 courtesy assistance",
      "priority 12 least urgent"
    ].freeze

    # Enhancer tags (zero or more per conversation)
    # Colors indicate severity: RED > YELLOW
    ENHANCER_TAGS = [
      # RED - High severity
      "priority enhancer time sensitive",
      "priority enhancer customer worried",
      "priority enhancer vip",
      "priority enhancer attorney involved",
      "priority enhancer super quick",
      # YELLOW - Medium severity
      "priority enhancer accelerator on thread",
      "priority enhancer multiple emails",
      "priority enhancer canned response",
      "priority enhancer request info",
      "priority enhancer 1+ day old"
    ].freeze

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

      # Format priority tags as numbered list for prompts
      def formatted_priority_tags
        PRIORITY_TAGS.map.with_index(1) do |tag, idx|
          "#{idx}. #{tag}"
        end.join("\n")
      end

      # Format enhancer tags as bullet list for prompts (excludes deterministic ones)
      def formatted_enhancer_tags
        ENHANCER_TAGS
          .reject { |t| DETERMINISTIC_ENHANCERS.include?(t) }
          .map { |tag| "- #{tag}" }
          .join("\n")
      end
    end
  end
end

