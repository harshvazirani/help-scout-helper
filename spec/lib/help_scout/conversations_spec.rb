# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScout::Conversations do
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

  def stub_token_request
    stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
      .to_return(status: 200, body: token_response, headers: { "Content-Type" => "application/json" })
  end

  let(:conversations_list_response) do
    {
      "_embedded" => {
        "conversations" => [
          { "id" => 1, "subject" => "Test 1", "status" => "active" },
          { "id" => 2, "subject" => "Test 2", "status" => "active" }
        ]
      },
      "page" => { "number" => 1, "size" => 25, "totalElements" => 2, "totalPages" => 1 }
    }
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

    describe ".unassigned" do
      it "returns active unassigned conversations sorted by createdAt asc" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations?query=%28assigned%3A%22Unassigned%22%29&sortField=createdAt&sortOrder=asc&status=active")
          .to_return(status: 200, body: conversations_list_response.to_json)

        result = described_class.unassigned

        expect(result.length).to eq(2)
        expect(result[0][:subject]).to eq("Test 1")
      end

      it "supports pagination" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations?page=2&pageSize=50&query=%28assigned%3A%22Unassigned%22%29&sortField=createdAt&sortOrder=asc&status=active")
          .to_return(status: 200, body: conversations_list_response.to_json)

        result = described_class.unassigned(page: 2, per_page: 50)

        expect(result).to be_an(Array)
      end
    end

    describe ".get_all_unassigned" do
      it "fetches all pages of unassigned conversations" do
        stub_token_request

        page1_response = {
          "_embedded" => { "conversations" => [{ "id" => 1 }, { "id" => 2 }] },
          "page" => { "number" => 1, "totalPages" => 2, "totalElements" => 4 }
        }
        page2_response = {
          "_embedded" => { "conversations" => [{ "id" => 3 }, { "id" => 4 }] },
          "page" => { "number" => 2, "totalPages" => 2, "totalElements" => 4 }
        }

        stub_request(:get, "https://api.helpscout.net/v2/conversations?pageSize=50&query=%28assigned%3A%22Unassigned%22%29&sortField=createdAt&sortOrder=asc&status=active")
          .to_return(status: 200, body: page1_response.to_json)
        stub_request(:get, "https://api.helpscout.net/v2/conversations?page=2&pageSize=50&query=%28assigned%3A%22Unassigned%22%29&sortField=createdAt&sortOrder=asc&status=active")
          .to_return(status: 200, body: page2_response.to_json)

        result = described_class.get_all_unassigned

        expect(result.length).to eq(4)
        expect(result.map { |c| c[:id] }).to eq([1, 2, 3, 4])
      end

      it "returns single page when only one page exists" do
        stub_token_request

        single_page_response = {
          "_embedded" => { "conversations" => [{ "id" => 1 }] },
          "page" => { "number" => 1, "totalPages" => 1, "totalElements" => 1 }
        }

        stub_request(:get, "https://api.helpscout.net/v2/conversations?pageSize=50&query=%28assigned%3A%22Unassigned%22%29&sortField=createdAt&sortOrder=asc&status=active")
          .to_return(status: 200, body: single_page_response.to_json)

        result = described_class.get_all_unassigned

        expect(result.length).to eq(1)
      end
    end

    describe ".get" do
      it "fetches conversation via default client" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 200, body: { id: 123, subject: "Test" }.to_json)

        result = described_class.get(123, embed: nil)

        expect(result[:id]).to eq(123)
        expect(result[:subject]).to eq("Test")
      end

      it "optionally fetches conversation with embedded threads" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123?embed=threads")
          .to_return(
            status: 200,
            body: { id: 123, _embedded: { threads: [{ id: 1, body: "Hello" }] } }.to_json
          )

        result = described_class.get(123)

        expect(result[:_embedded][:threads].length).to eq(1)
      end
    end

    describe ".update_tags" do
      it "updates conversation tags" do
        stub_token_request
        stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .with(body: { tags: ["new-tag"] }.to_json)
          .to_return(status: 204, body: "")

        result = described_class.update_tags(123, ["new-tag"])

        expect(result).to eq({})
      end
    end
  end

  describe "instance methods" do
    let(:conversation_data) do
      {
        id: 123,
        subject: "Test Conversation",
        tags: [
          { tag: "urgent" },
          { tag: "billing" }
        ],
        _embedded: {
          threads: [
            { id: 1, type: "customer", body: "First customer message" },
            { id: 2, type: "message", body: "Agent reply" },
            { id: 3, type: "customer", body: "Second customer message" }
          ]
        }
      }
    end

    let(:mock_client) { instance_double(HelpScout::ApiClient) }
    let(:conversation) { described_class.new(123, client: mock_client) }

    before do
      allow(mock_client).to receive(:get_conversation)
        .with(123, embed: :threads)
        .and_return(conversation_data)
    end

    describe "#initialize" do
      it "sets conversation_id" do
        expect(conversation.conversation_id).to eq(123)
      end

      it "accepts optional client" do
        conv = described_class.new(456, client: mock_client)
        expect(conv.conversation_id).to eq(456)
      end
    end

    describe "#conversation" do
      it "fetches conversation with embedded threads" do
        result = conversation.conversation

        expect(result[:id]).to eq(123)
        expect(result[:subject]).to eq("Test Conversation")
        expect(mock_client).to have_received(:get_conversation).once
      end

      it "memoizes the result" do
        conversation.conversation
        conversation.conversation
        conversation.conversation

        expect(mock_client).to have_received(:get_conversation).once
      end
    end

    describe "#threads" do
      it "returns array of threads" do
        result = conversation.threads

        expect(result.length).to eq(3)
        expect(result[0][:id]).to eq(1)
        expect(result[0][:type]).to eq("customer")
      end

      it "memoizes the result" do
        conversation.threads
        conversation.threads

        expect(mock_client).to have_received(:get_conversation).once
      end

      it "returns empty array when no threads" do
        allow(mock_client).to receive(:get_conversation)
          .and_return({ _embedded: {} })

        conv = described_class.new(456, client: mock_client)
        expect(conv.threads).to eq([])
      end
    end

    describe "#tags" do
      it "returns array of tag names" do
        expect(conversation.tags).to eq(["urgent", "billing"])
      end

      it "handles conversations without tags" do
        allow(mock_client).to receive(:get_conversation)
          .and_return({ id: 456 })

        conv = described_class.new(456, client: mock_client)
        expect(conv.tags).to eq([])
      end
    end

    describe "#latest_thread" do
      it "returns the first thread" do
        thread = conversation.latest_thread

        expect(thread[:id]).to eq(1)
        expect(thread[:type]).to eq("customer")
      end

      it "returns nil when no threads" do
        allow(mock_client).to receive(:get_conversation)
          .and_return({ _embedded: { threads: [] } })

        conv = described_class.new(456, client: mock_client)
        expect(conv.latest_thread).to be_nil
      end
    end

    describe "#latest_customer_thread" do
      it "returns the first customer thread" do
        thread = conversation.latest_customer_thread

        expect(thread[:id]).to eq(1)
        expect(thread[:type]).to eq("customer")
      end

      it "returns nil when no customer threads" do
        allow(mock_client).to receive(:get_conversation)
          .and_return({ _embedded: { threads: [{ id: 1, type: "message" }] } })

        conv = described_class.new(456, client: mock_client)
        expect(conv.latest_customer_thread).to be_nil
      end
    end

    describe "#latest_agent_reply" do
      it "returns the first agent reply (type: message)" do
        thread = conversation.latest_agent_reply

        expect(thread[:id]).to eq(2)
        expect(thread[:type]).to eq("message")
      end
    end

    describe "#customer_messages_since_last_agent_reply" do
      it "counts customer messages before first agent reply" do
        expect(conversation.customer_messages_since_last_agent_reply).to eq(1)
      end

      it "counts multiple customer messages when no agent reply yet" do
        allow(mock_client).to receive(:get_conversation).and_return({
          _embedded: {
            threads: [
              { id: 2, type: "customer", body: "Second message" },
              { id: 1, type: "customer", body: "First message" }
            ]
          }
        })

        conv = described_class.new(456, client: mock_client)
        expect(conv.customer_messages_since_last_agent_reply).to eq(2)
      end

      it "returns zero when agent reply is most recent" do
        allow(mock_client).to receive(:get_conversation).and_return({
          _embedded: {
            threads: [
              { id: 2, type: "message", body: "Agent reply" },
              { id: 1, type: "customer", body: "Customer message" }
            ]
          }
        })

        conv = described_class.new(456, client: mock_client)
        expect(conv.customer_messages_since_last_agent_reply).to eq(0)
      end
    end

    describe "memoization efficiency" do
      it "fetches conversation data only once for multiple operations" do
        conversation.threads
        conversation.latest_thread
        conversation.latest_customer_thread
        conversation.latest_agent_reply
        conversation.customer_messages_since_last_agent_reply
        conversation.tags

        expect(mock_client).to have_received(:get_conversation).once
      end
    end
  end
end

