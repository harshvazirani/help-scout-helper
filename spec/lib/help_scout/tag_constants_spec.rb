# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScout::TagConstants do
  describe "PRIORITY_TAGS" do
    it "includes all priority levels from 1 to 12" do
      (1..12).each do |level|
        matching_tag = described_class::PRIORITY_TAGS.find { |tag| tag.start_with?("priority #{level} ") }
        expect(matching_tag).to be_present, "Missing priority #{level} tag"
      end
    end

    it "is frozen to prevent modification" do
      expect(described_class::PRIORITY_TAGS).to be_frozen
    end
  end

  describe "ENHANCER_TAGS" do
    it "contains exactly 10 enhancer tags" do
      expect(described_class::ENHANCER_TAGS.size).to eq(10)
    end

    it "all start with 'priority enhancer'" do
      described_class::ENHANCER_TAGS.each do |tag|
        expect(tag).to start_with("priority enhancer")
      end
    end

    it "is frozen to prevent modification" do
      expect(described_class::ENHANCER_TAGS).to be_frozen
    end
  end

  describe "MANAGED_TAGS" do
    it "includes all priority and enhancer tags" do
      expect(described_class::MANAGED_TAGS).to match_array(
        described_class::PRIORITY_TAGS + described_class::ENHANCER_TAGS
      )
    end

    it "is frozen to prevent modification" do
      expect(described_class::MANAGED_TAGS).to be_frozen
    end
  end

  describe "DEFAULT_PRIORITY_TAG" do
    it "is priority 8 general" do
      expect(described_class::DEFAULT_PRIORITY_TAG).to eq("priority 8 general")
    end

    it "is a valid priority tag" do
      expect(described_class::PRIORITY_TAGS).to include(described_class::DEFAULT_PRIORITY_TAG)
    end
  end

  describe "DETERMINISTIC_ENHANCERS" do
    it "includes the time-based enhancers" do
      expect(described_class::DETERMINISTIC_ENHANCERS).to include("priority enhancer 1+ day old")
      expect(described_class::DETERMINISTIC_ENHANCERS).to include("priority enhancer multiple emails")
    end

    it "are all valid enhancer tags" do
      described_class::DETERMINISTIC_ENHANCERS.each do |tag|
        expect(described_class::ENHANCER_TAGS).to include(tag)
      end
    end
  end

  describe ".priority_tag?" do
    it "returns true for valid priority tags" do
      expect(described_class.priority_tag?("priority 1 current / impending legal crisis")).to be true
      expect(described_class.priority_tag?("priority 8 general")).to be true
      expect(described_class.priority_tag?("priority 12 least urgent")).to be true
    end

    it "is case-insensitive" do
      expect(described_class.priority_tag?("PRIORITY 8 GENERAL")).to be true
      expect(described_class.priority_tag?("Priority 8 General")).to be true
    end

    it "returns false for enhancer tags" do
      expect(described_class.priority_tag?("priority enhancer time sensitive")).to be false
    end

    it "returns false for unknown tags" do
      expect(described_class.priority_tag?("unknown tag")).to be false
      expect(described_class.priority_tag?("priority 99 fake")).to be false
    end
  end

  describe ".enhancer_tag?" do
    it "returns true for valid enhancer tags" do
      expect(described_class.enhancer_tag?("priority enhancer time sensitive")).to be true
      expect(described_class.enhancer_tag?("priority enhancer customer worried")).to be true
    end

    it "is case-insensitive" do
      expect(described_class.enhancer_tag?("PRIORITY ENHANCER VIP")).to be true
      expect(described_class.enhancer_tag?("Priority Enhancer Vip")).to be true
    end

    it "returns false for priority tags" do
      expect(described_class.enhancer_tag?("priority 8 general")).to be false
    end

    it "returns false for unknown tags" do
      expect(described_class.enhancer_tag?("unknown enhancer")).to be false
    end
  end

  describe ".managed_tag?" do
    it "returns true for priority tags" do
      expect(described_class.managed_tag?("priority 8 general")).to be true
    end

    it "returns true for enhancer tags" do
      expect(described_class.managed_tag?("priority enhancer vip")).to be true
    end

    it "returns false for unmanaged tags" do
      expect(described_class.managed_tag?("custom-tag")).to be false
      expect(described_class.managed_tag?("billing-issue")).to be false
    end
  end

  describe ".canonical_priority_tag" do
    it "returns canonical form for valid tags" do
      expect(described_class.canonical_priority_tag("PRIORITY 8 GENERAL")).to eq("priority 8 general")
      expect(described_class.canonical_priority_tag("priority 8 general")).to eq("priority 8 general")
    end

    it "returns nil for invalid tags" do
      expect(described_class.canonical_priority_tag("unknown")).to be_nil
    end
  end

  describe ".canonical_enhancer_tag" do
    it "returns canonical form for valid tags" do
      expect(described_class.canonical_enhancer_tag("PRIORITY ENHANCER VIP")).to eq("priority enhancer vip")
      expect(described_class.canonical_enhancer_tag("priority enhancer vip")).to eq("priority enhancer vip")
    end

    it "returns nil for invalid tags" do
      expect(described_class.canonical_enhancer_tag("unknown")).to be_nil
    end
  end

  describe ".canonical_tag" do
    it "returns canonical form for priority tags" do
      expect(described_class.canonical_tag("PRIORITY 8 GENERAL")).to eq("priority 8 general")
    end

    it "returns canonical form for enhancer tags" do
      expect(described_class.canonical_tag("PRIORITY ENHANCER VIP")).to eq("priority enhancer vip")
    end

    it "returns nil for unknown tags" do
      expect(described_class.canonical_tag("unknown")).to be_nil
    end
  end

  describe ".normalize_tag" do
    it "lowercases and strips whitespace" do
      expect(described_class.normalize_tag("  PRIORITY 8 GENERAL  ")).to eq("priority 8 general")
    end

    it "handles nil gracefully" do
      expect(described_class.normalize_tag(nil)).to eq("")
    end

    it "removes unicode dashes so historical tag variants still match" do
      tag_with_em_dash = "Priority 1 — Current / Impending Legal Crisis"

      expect(described_class.normalize_tag(tag_with_em_dash)).to eq("priority 1 current / impending legal crisis")
    end
  end

  describe ".priority_number" do
    it "extracts priority number from valid tags" do
      expect(described_class.priority_number("priority 1 current / impending legal crisis")).to eq(1)
      expect(described_class.priority_number("priority 8 general")).to eq(8)
      expect(described_class.priority_number("priority 12 least urgent")).to eq(12)
    end

    it "is case-insensitive" do
      expect(described_class.priority_number("PRIORITY 5 INCORPORATION PRE-SALES")).to eq(5)
    end

    it "returns nil for non-priority tags" do
      expect(described_class.priority_number("priority enhancer vip")).to be_nil
      expect(described_class.priority_number("unknown")).to be_nil
    end
  end

  describe ".formatted_priority_tags" do
    it "returns numbered list of priority tags with descriptions" do
      result = described_class.formatted_priority_tags

      expect(result).to include("1. **priority 1 current / impending legal crisis**: Active legal emergency")
      expect(result).to include("12. **priority 12 least urgent**: Lowest priority")
    end

    it "includes all 12 priority tags" do
      result = described_class.formatted_priority_tags
      lines = result.split("\n")

      expect(lines.size).to eq(12)
    end
  end

  describe ".formatted_enhancer_tags" do
    it "returns formatted list with descriptions and severity grouping" do
      result = described_class.formatted_enhancer_tags

      expect(result).to include("**RED enhancers (high severity):**")
      expect(result).to include("**YELLOW enhancers (medium severity):**")
      expect(result).to include("- `priority enhancer time sensitive`:")
      expect(result).to include("- `priority enhancer vip`:")
    end

    it "excludes deterministic enhancers" do
      result = described_class.formatted_enhancer_tags

      expect(result).not_to include("priority enhancer 1+ day old")
      expect(result).not_to include("priority enhancer multiple emails")
    end

    it "includes non-deterministic enhancers with severity headers" do
      result = described_class.formatted_enhancer_tags
      lines = result.split("\n")

      # 10 total enhancers - 2 deterministic = 8 tags + 2 severity headers = 10 lines
      expect(lines.size).to eq(10)
    end
  end
end
