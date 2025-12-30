# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScoutWebhookDelivery, type: :model do
  let(:valid_attributes) do
    {
      conversation_id: 12345,
      event_name: "convo.customer.reply.created",
      received_at: Time.current,
      status: :received
    }
  end

  describe "validations" do
    it "is valid with valid attributes" do
      delivery = described_class.new(valid_attributes)
      expect(delivery).to be_valid
    end

    it "requires conversation_id" do
      delivery = described_class.new(valid_attributes.merge(conversation_id: nil))
      expect(delivery).not_to be_valid
      expect(delivery.errors[:conversation_id]).to include("can't be blank")
    end

    it "requires event_name" do
      delivery = described_class.new(valid_attributes.merge(event_name: nil))
      expect(delivery).not_to be_valid
      expect(delivery.errors[:event_name]).to include("can't be blank")
    end

    it "requires received_at" do
      delivery = described_class.new(valid_attributes.merge(received_at: nil))
      expect(delivery).not_to be_valid
      expect(delivery.errors[:received_at]).to include("can't be blank")
    end
  end

  describe "status enum" do
    it "defaults to received" do
      delivery = described_class.new(valid_attributes.except(:status))
      expect(delivery.status).to eq("received")
    end

    it "supports all defined statuses" do
      %i[received enqueued processed skipped failed].each do |status|
        delivery = described_class.new(valid_attributes.merge(status: status))
        expect(delivery.status).to eq(status.to_s)
      end
    end
  end

  describe "AASM state transitions" do
    let(:delivery) { described_class.create!(valid_attributes) }

    describe "initial state" do
      it "starts in received state" do
        expect(delivery.received?).to be true
      end
    end

    describe "#enqueue!" do
      it "transitions from received to enqueued" do
        expect { delivery.enqueue! }
          .to change { delivery.status }.from("received").to("enqueued")
        expect(delivery.enqueued?).to be true
      end

      it "raises error when called from invalid state" do
        delivery.enqueue!
        delivery.process!
        expect { delivery.enqueue! }.to raise_error(AASM::InvalidTransition)
      end
    end

    describe "#process!" do
      it "transitions from enqueued to processed" do
        delivery.enqueue!
        expect { delivery.process! }
          .to change { delivery.status }.from("enqueued").to("processed")
        expect(delivery.processed?).to be true
      end

      it "raises error when called from received state" do
        expect { delivery.process! }.to raise_error(AASM::InvalidTransition)
      end
    end

    describe "#skip!" do
      it "transitions from received to skipped" do
        expect { delivery.skip! }
          .to change { delivery.status }.from("received").to("skipped")
        expect(delivery.skipped?).to be true
      end

      it "transitions from enqueued to skipped" do
        delivery.enqueue!
        expect { delivery.skip! }
          .to change { delivery.status }.from("enqueued").to("skipped")
        expect(delivery.skipped?).to be true
      end

      it "raises error when called from processed state" do
        delivery.enqueue!
        delivery.process!
        expect { delivery.skip! }.to raise_error(AASM::InvalidTransition)
      end
    end

    describe "#fail!" do
      it "transitions from enqueued to failed" do
        delivery.enqueue!
        expect { delivery.fail! }
          .to change { delivery.status }.from("enqueued").to("failed")
        expect(delivery.failed?).to be true
      end

      it "raises error when called from received state" do
        expect { delivery.fail! }.to raise_error(AASM::InvalidTransition)
      end
    end

    describe "state query methods" do
      it "provides query methods for each state" do
        expect(delivery).to respond_to(:received?)
        expect(delivery).to respond_to(:enqueued?)
        expect(delivery).to respond_to(:processed?)
        expect(delivery).to respond_to(:skipped?)
        expect(delivery).to respond_to(:failed?)
      end
    end
  end

  describe "scopes" do
    describe ".for_conversation" do
      it "returns deliveries for the specified conversation" do
        delivery1 = described_class.create!(valid_attributes.merge(conversation_id: 111))
        delivery2 = described_class.create!(valid_attributes.merge(conversation_id: 222))
        described_class.create!(valid_attributes.merge(conversation_id: 333))

        result = described_class.for_conversation(111)
        expect(result).to contain_exactly(delivery1)
        expect(result).not_to include(delivery2)
      end
    end

    describe ".recent" do
      it "returns deliveries ordered by received_at desc" do
        old = described_class.create!(valid_attributes.merge(received_at: 2.hours.ago))
        new = described_class.create!(valid_attributes.merge(received_at: 1.minute.ago))

        result = described_class.recent.to_a
        new_index = result.index(new)
        old_index = result.index(old)

        expect(new_index).not_to be_nil
        expect(old_index).not_to be_nil
        expect(new_index).to be < old_index
      end

      it "limits to specified count" do
        5.times { |i| described_class.create!(valid_attributes.merge(received_at: i.minutes.ago)) }

        result = described_class.recent(3)
        expect(result.count).to eq(3)
      end

      it "defaults to 10 records" do
        15.times { |i| described_class.create!(valid_attributes.merge(received_at: i.minutes.ago)) }

        result = described_class.recent
        expect(result.count).to eq(10)
      end
    end
  end
end
