# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScout::TagDiffEngine do
  include ActiveSupport::Testing::TimeHelpers

  let(:engine) { described_class.new }
  let(:reference_time) { Time.utc(2024, 1, 16, 12, 0, 0) }

  # Helper to create a mock conversation object
  def mock_conversation(tags: [], customer_waiting_since: nil, unreplied_email_count: 0)
    double("Conversation").tap do |conv|
      allow(conv).to receive(:tags).and_return(tags)
      allow(conv).to receive(:customer_waiting_since).and_return(customer_waiting_since)
      allow(conv).to receive(:unreplied_customer_messages).with("email").and_return(unreplied_email_count)
    end
  end

  describe "#compute" do
    context "with basic tag diffing" do
      it "preserves unmanaged tags" do
        conversation = mock_conversation(tags: ["billing-issue", "new-customer"])
        result = engine.compute(conversation, "priority 8 general", [])

        expect(result[:unmanaged_preserved]).to contain_exactly("billing-issue", "new-customer")
        expect(result[:final_tags]).to include("billing-issue", "new-customer")
      end

      it "includes exactly one priority tag" do
        conversation = mock_conversation(tags: [])
        result = engine.compute(conversation, "priority 5 incorporation pre-sales", [])

        priority_tags = result[:final_tags].select { |t| HelpScout::TagConstants.priority_tag?(t) }
        expect(priority_tags.size).to eq(1)
        expect(priority_tags.first).to eq("priority 5 incorporation pre-sales")
      end

      it "includes requested enhancer tags" do
        conversation = mock_conversation(tags: [])
        result = engine.compute(conversation, "priority 8 general", ["priority enhancer time sensitive", "priority enhancer vip"])

        expect(result[:final_tags]).to include(
          "priority enhancer time sensitive",
          "priority enhancer vip"
        )
      end

      it "returns final tags in order: unmanaged + priority + enhancers" do
        conversation = mock_conversation(tags: ["billing", "urgent"])
        result = engine.compute(conversation, "priority 3 gating incorporation", ["priority enhancer customer worried"])

        expect(result[:final_tags]).to eq([
          "billing",
          "urgent",
          "priority 3 gating incorporation",
          "priority enhancer customer worried"
        ])
      end
    end

    context "when replacing priority tag" do
      it "removes old priority and adds new priority" do
        conversation = mock_conversation(tags: ["priority 8 general", "new-customer"])
        result = engine.compute(conversation, "priority 3 gating incorporation", [])

        expect(result[:final_tags]).to include("priority 3 gating incorporation")
        expect(result[:final_tags]).not_to include("priority 8 general")
        expect(result[:priority_changed]).to be true
        expect(result[:added]).to include("priority 3 gating incorporation")
        expect(result[:removed]).to include("priority 8 general")
      end

      it "reports no change when priority stays the same" do
        conversation = mock_conversation(tags: ["priority 8 general"])
        result = engine.compute(conversation, "priority 8 general", [])

        expect(result[:priority_changed]).to be false
        expect(result[:added]).to be_empty
        expect(result[:removed]).to be_empty
      end
    end

    context "when multiple priority tags exist (edge case)" do
      it "picks lowest number (most urgent) and replaces with desired" do
        conversation = mock_conversation(tags: ["priority 8 general", "priority 3 gating incorporation", "priority 12 least urgent"])
        result = engine.compute(conversation, "priority 5 incorporation pre-sales", [])

        priority_tags = result[:final_tags].select { |t| HelpScout::TagConstants.priority_tag?(t) }
        expect(priority_tags.size).to eq(1)
        expect(priority_tags.first).to eq("priority 5 incorporation pre-sales")
      end
    end

    context "with enhancer tag changes" do
      it "adds new enhancers" do
        conversation = mock_conversation(tags: ["priority 8 general"])
        result = engine.compute(conversation, "priority 8 general", ["priority enhancer time sensitive"])

        expect(result[:added]).to include("priority enhancer time sensitive")
        expect(result[:final_tags]).to include("priority enhancer time sensitive")
      end

      it "removes old enhancers not in desired list" do
        conversation = mock_conversation(tags: [
          "priority 8 general",
          "priority enhancer customer worried",
          "priority enhancer request info"
        ])
        result = engine.compute(conversation, "priority 8 general", ["priority enhancer time sensitive"])

        expect(result[:removed]).to contain_exactly(
          "priority enhancer customer worried",
          "priority enhancer request info"
        )
        expect(result[:added]).to contain_exactly("priority enhancer time sensitive")
      end

      it "preserves enhancers that are still desired" do
        conversation = mock_conversation(tags: [
          "priority 8 general",
          "priority enhancer time sensitive"
        ])
        result = engine.compute(conversation, "priority 8 general", ["priority enhancer time sensitive"])

        expect(result[:added]).to be_empty
        expect(result[:removed]).to be_empty
        expect(result[:final_tags]).to include("priority enhancer time sensitive")
      end
    end

    context "with case-insensitive matching" do
      it "normalizes uppercase priority tags" do
        conversation = mock_conversation(tags: ["PRIORITY 8 GENERAL"])
        result = engine.compute(conversation, "PRIORITY 5 INCORPORATION PRE-SALES", [])

        expect(result[:final_tags]).to include("priority 5 incorporation pre-sales")
        expect(result[:final_tags]).not_to include("PRIORITY 5 INCORPORATION PRE-SALES")
      end

      it "normalizes uppercase enhancer tags" do
        conversation = mock_conversation(tags: [])
        result = engine.compute(conversation, "priority 8 general", ["PRIORITY ENHANCER VIP"])

        expect(result[:final_tags]).to include("priority enhancer vip")
        expect(result[:final_tags]).not_to include("PRIORITY ENHANCER VIP")
      end
    end

    context "with unknown/invalid tags" do
      it "rejects unknown priority tag and uses default" do
        conversation = mock_conversation(tags: [])
        result = engine.compute(conversation, "priority 99 fake tag", [])

        expect(result[:final_tags]).to include(HelpScout::TagConstants::DEFAULT_PRIORITY_TAG)
        expect(result[:final_tags]).not_to include("priority 99 fake tag")
      end

      it "drops unknown enhancer tags" do
        conversation = mock_conversation(tags: [])
        result = engine.compute(conversation, "priority 8 general", ["priority enhancer unknown", "priority enhancer vip"])

        expect(result[:final_tags]).to include("priority enhancer vip")
        expect(result[:final_tags]).not_to include("priority enhancer unknown")
      end

      it "handles nil enhancers gracefully" do
        conversation = mock_conversation(tags: [])
        result = engine.compute(conversation, "priority 8 general", nil)

        # nil enhancers are handled via safe navigation operator
        expect(result[:final_tags]).to eq(["priority 8 general"])
      end

      it "handles empty priority tag and uses default" do
        conversation = mock_conversation(tags: [])
        result = engine.compute(conversation, "", [])

        expect(result[:final_tags]).to include(HelpScout::TagConstants::DEFAULT_PRIORITY_TAG)
      end
    end

    context "with deterministic enhancers" do
      it "adds '1+ day old' when customer waiting since > 24h old" do
        travel_to(reference_time) do
          conversation = mock_conversation(tags: [], customer_waiting_since: reference_time - 25.hours)
          result = engine.compute(conversation, "priority 8 general", [])

          expect(result[:final_tags]).to include("priority enhancer 1+ day old")
        end
      end

      it "does not add '1+ day old' when customer waiting since < 24h old" do
        travel_to(reference_time) do
          conversation = mock_conversation(tags: [], customer_waiting_since: reference_time - 1.hour)
          result = engine.compute(conversation, "priority 8 general", [])

          expect(result[:final_tags]).not_to include("priority enhancer 1+ day old")
        end
      end

      it "does not add '1+ day old' when customer is not waiting (nil customer_waiting_since)" do
        # Customer not waiting means agent replied or no customer message
        conversation = mock_conversation(tags: [], customer_waiting_since: nil)
        result = engine.compute(conversation, "priority 8 general", [])

        expect(result[:final_tags]).not_to include("priority enhancer 1+ day old")
      end

      it "adds 'multiple emails' when 2+ customer email messages since last agent reply" do
        conversation = mock_conversation(tags: [], unreplied_email_count: 2)
        result = engine.compute(conversation, "priority 8 general", [])

        expect(result[:final_tags]).to include("priority enhancer multiple emails")
      end

      it "does not add 'multiple emails' with only 1 customer email message" do
        conversation = mock_conversation(tags: [], unreplied_email_count: 1)
        result = engine.compute(conversation, "priority 8 general", [])

        expect(result[:final_tags]).not_to include("priority enhancer multiple emails")
      end

      it "does not add 'multiple emails' with zero customer email messages" do
        conversation = mock_conversation(tags: [], unreplied_email_count: 0)
        result = engine.compute(conversation, "priority 8 general", [])

        expect(result[:final_tags]).not_to include("priority enhancer multiple emails")
      end

      it "strips deterministic enhancers from LLM-provided list" do
        # LLM tries to add deterministic enhancers directly - they should be ignored
        # and computed from conversation data instead
        conversation = mock_conversation(tags: [])
        result = engine.compute(conversation, "priority 8 general", [
          "priority enhancer 1+ day old",
          "priority enhancer multiple emails",
          "priority enhancer vip"
        ])

        # With no waiting time and no emails, deterministic enhancers should not be added
        expect(result[:final_tags]).not_to include("priority enhancer 1+ day old")
        expect(result[:final_tags]).not_to include("priority enhancer multiple emails")
        # VIP should still be present (non-deterministic)
        expect(result[:final_tags]).to include("priority enhancer vip")
      end

      it "combines deterministic and LLM-provided enhancers" do
        travel_to(reference_time) do
          conversation = mock_conversation(
            tags: [],
            customer_waiting_since: reference_time - 25.hours,
            unreplied_email_count: 2
          )
          result = engine.compute(conversation, "priority 8 general", ["priority enhancer vip"])

          expect(result[:final_tags]).to include("priority enhancer 1+ day old")
          expect(result[:final_tags]).to include("priority enhancer multiple emails")
          expect(result[:final_tags]).to include("priority enhancer vip")
        end
      end
    end

    context "with empty inputs" do
      it "handles empty current tags" do
        conversation = mock_conversation(tags: [])
        result = engine.compute(conversation, "priority 8 general", [])

        expect(result[:final_tags]).to eq(["priority 8 general"])
        expect(result[:unmanaged_preserved]).to be_empty
      end

      it "handles conversation with all unmanaged tags" do
        conversation = mock_conversation(tags: ["billing", "urgent", "vip-customer"])
        result = engine.compute(conversation, "priority 8 general", [])

        expect(result[:unmanaged_preserved]).to contain_exactly("billing", "urgent", "vip-customer")
        expect(result[:final_tags]).to contain_exactly(
          "billing", "urgent", "vip-customer", "priority 8 general"
        )
      end
    end

    context "deduplication" do
      it "deduplicates enhancer tags" do
        conversation = mock_conversation(tags: [])
        result = engine.compute(conversation, "priority 8 general", [
          "priority enhancer vip",
          "priority enhancer vip",
          "PRIORITY ENHANCER VIP"
        ])

        vip_count = result[:final_tags].count { |t| t == "priority enhancer vip" }
        expect(vip_count).to eq(1)
      end
    end
  end
end
