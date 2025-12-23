# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScout::Threads do
  let(:client_id) { "test_client_id" }
  let(:client_secret) { "test_client_secret" }
  let(:access_token) { "test_access_token_abc123" }
  let(:mock_client) { instance_double(HelpScout::ApiClient) }

  let(:token_response) do
    {
      access_token: access_token,
      token_type: "bearer",
      expires_in: 172_800
    }.to_json
  end

  # Per Help Scout API docs, agent replies have type "message" (not "reply")
  # Thread types are: customer, message, note, lineitem, phone, chat, etc.
  let(:threads_response) do
    {
      _embedded: {
        threads: [
          { id: 1, type: "customer", body: "Customer message 1", createdAt: "2025-12-23T10:00:00Z" },
          { id: 2, type: "message", body: "Agent reply", createdAt: "2025-12-23T11:00:00Z" },
          { id: 3, type: "customer", body: "Customer message 2", createdAt: "2025-12-23T12:00:00Z" }
        ]
      }
    }
  end

  def stub_token_request
    stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
      .to_return(status: 200, body: token_response, headers: { "Content-Type" => "application/json" })
  end

  describe "class methods" do
    before do
      # Reset the default client between tests
      described_class.instance_variable_set(:@default_client, nil)
      # Set ENV vars for ApiClient initialization
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("HELPSCOUT_APP_ID").and_return(client_id)
      allow(ENV).to receive(:[]).with("HELPSCOUT_APP_SECRET").and_return(client_secret)
    end

    describe ".list" do
      it "returns array of threads" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 200, body: threads_response.to_json)

        result = described_class.list(123)

        expect(result.length).to eq(3)
        expect(result[0]["id"]).to eq(1)
      end

      it "returns empty array when no threads" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 200, body: { _embedded: { threads: [] } }.to_json)

        result = described_class.list(123)

        expect(result).to eq([])
      end

      it "returns empty array when _embedded is missing" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 200, body: {}.to_json)

        result = described_class.list(123)

        expect(result).to eq([])
      end
    end

    describe ".latest" do
      it "returns the first thread" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 200, body: threads_response.to_json)

        result = described_class.latest(123)

        expect(result["id"]).to eq(1)
        expect(result["type"]).to eq("customer")
      end

      it "returns nil when no threads" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 200, body: { _embedded: { threads: [] } }.to_json)

        expect(described_class.latest(123)).to be_nil
      end
    end

    describe ".latest_customer" do
      it "returns the first customer thread" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 200, body: threads_response.to_json)

        result = described_class.latest_customer(123)

        expect(result["id"]).to eq(1)
        expect(result["type"]).to eq("customer")
      end

      it "returns nil when no customer threads" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 200, body: { _embedded: { threads: [{ id: 1, type: "message" }] } }.to_json)

        expect(described_class.latest_customer(123)).to be_nil
      end
    end

    describe ".latest_agent_reply" do
      it "returns the first agent reply (type: message)" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 200, body: threads_response.to_json)

        result = described_class.latest_agent_reply(123)

        expect(result["id"]).to eq(2)
        expect(result["type"]).to eq("message")
      end
    end

    describe ".customer_messages_since_last_agent_reply" do
      it "counts customer messages before first agent reply" do
        # Threads are ordered newest first, so:
        # [0] customer message 1 (newest)
        # [1] agent message (reply)
        # [2] customer message 2
        # Should count 1 (only the first customer message before hitting agent reply)
        response = {
          _embedded: {
            threads: [
              { id: 3, type: "customer", body: "Latest customer message" },
              { id: 2, type: "message", body: "Agent reply" },
              { id: 1, type: "customer", body: "First customer message" }
            ]
          }
        }

        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 200, body: response.to_json)

        expect(described_class.customer_messages_since_last_agent_reply(123)).to eq(1)
      end

      it "counts multiple customer messages when no agent reply yet" do
        response = {
          _embedded: {
            threads: [
              { id: 2, type: "customer", body: "Second message" },
              { id: 1, type: "customer", body: "First message" }
            ]
          }
        }

        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 200, body: response.to_json)

        expect(described_class.customer_messages_since_last_agent_reply(123)).to eq(2)
      end

      it "returns zero when agent reply is most recent" do
        response = {
          _embedded: {
            threads: [
              { id: 2, type: "message", body: "Agent reply" },
              { id: 1, type: "customer", body: "Customer message" }
            ]
          }
        }

        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 200, body: response.to_json)

        expect(described_class.customer_messages_since_last_agent_reply(123)).to eq(0)
      end
    end
  end

  describe "instance methods" do
    subject(:threads) { described_class.new(mock_client) }

    describe "#list" do
      it "delegates to client and extracts threads" do
        expect(mock_client).to receive(:fetch_conversation_threads).with(123).and_return(threads_response.deep_stringify_keys)

        result = threads.list(123)

        expect(result.length).to eq(3)
      end
    end

    describe "#latest" do
      it "returns first thread from list" do
        expect(mock_client).to receive(:fetch_conversation_threads).with(123).and_return(threads_response.deep_stringify_keys)

        result = threads.latest(123)

        expect(result["id"]).to eq(1)
      end
    end

    describe "#latest_customer" do
      it "returns first customer thread" do
        expect(mock_client).to receive(:fetch_conversation_threads).with(123).and_return(threads_response.deep_stringify_keys)

        result = threads.latest_customer(123)

        expect(result["type"]).to eq("customer")
      end
    end

    describe "#latest_agent_reply" do
      it "returns first agent reply (type: message)" do
        expect(mock_client).to receive(:fetch_conversation_threads).with(123).and_return(threads_response.deep_stringify_keys)

        result = threads.latest_agent_reply(123)

        expect(result["type"]).to eq("message")
      end
    end

    describe "#customer_messages_since_last_agent_reply" do
      it "counts customer messages before agent reply" do
        # Customer, reply, customer - should count 1
        expect(mock_client).to receive(:fetch_conversation_threads).with(123).and_return(threads_response.deep_stringify_keys)

        expect(threads.customer_messages_since_last_agent_reply(123)).to eq(1)
      end
    end
  end
end

