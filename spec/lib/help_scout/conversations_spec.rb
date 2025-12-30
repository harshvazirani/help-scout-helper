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
      allow(ENV).to receive(:[]).with("HELP_SCOUT_MAILBOX_ID").and_return(nil)
      # Stub the constant since it's evaluated at class load time
      stub_const("HelpScout::ApiClient::MAILBOX_ID", nil)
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

        stub_request(:get, "https://api.helpscout.net/v2/conversations")
          .with(query: hash_including("query" => '(assigned:"Unassigned")', "sortField" => "createdAt", "sortOrder" => "asc", "status" => "all"))
          .to_return(status: 200, body: page1_response.to_json)
        stub_request(:get, "https://api.helpscout.net/v2/conversations")
          .with(query: hash_including("page" => "2", "query" => '(assigned:"Unassigned")', "sortField" => "createdAt", "sortOrder" => "asc", "status" => "all"))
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

        stub_request(:get, "https://api.helpscout.net/v2/conversations")
          .with(query: hash_including("query" => '(assigned:"Unassigned")', "sortField" => "createdAt", "sortOrder" => "asc", "status" => "all"))
          .to_return(status: 200, body: single_page_response.to_json)

        result = described_class.get_all_unassigned

        expect(result.length).to eq(1)
      end

      it "respects max_pages limit" do
        stub_token_request

        page1_response = {
          "_embedded" => { "conversations" => [{ "id" => 1 }, { "id" => 2 }] },
          "page" => { "number" => 1, "totalPages" => 5, "totalElements" => 10 }
        }
        page2_response = {
          "_embedded" => { "conversations" => [{ "id" => 3 }, { "id" => 4 }] },
          "page" => { "number" => 2, "totalPages" => 5, "totalElements" => 10 }
        }

        stub_request(:get, "https://api.helpscout.net/v2/conversations")
          .with(query: hash_including("query" => '(assigned:"Unassigned")', "sortField" => "createdAt", "sortOrder" => "asc", "status" => "all"))
          .to_return(status: 200, body: page1_response.to_json)
        stub_request(:get, "https://api.helpscout.net/v2/conversations")
          .with(query: hash_including("page" => "2", "query" => '(assigned:"Unassigned")', "sortField" => "createdAt", "sortOrder" => "asc", "status" => "all"))
          .to_return(status: 200, body: page2_response.to_json)

        result = described_class.get_all_unassigned(per_page: 25, max_pages: 2)

        expect(result.length).to eq(4)
        expect(result.map { |c| c[:id] }).to eq([1, 2, 3, 4])
      end

      it "stops at max_pages even if more pages exist" do
        stub_token_request

        page1_response = {
          "_embedded" => { "conversations" => [{ "id" => 1 }] },
          "page" => { "number" => 1, "totalPages" => 10, "totalElements" => 10 }
        }
        page2_response = {
          "_embedded" => { "conversations" => [{ "id" => 2 }] },
          "page" => { "number" => 2, "totalPages" => 10, "totalElements" => 10 }
        }

        stub_request(:get, "https://api.helpscout.net/v2/conversations")
          .with(query: hash_including("query" => '(assigned:"Unassigned")', "sortField" => "createdAt", "sortOrder" => "asc", "status" => "all"))
          .to_return(status: 200, body: page1_response.to_json)
        stub_request(:get, "https://api.helpscout.net/v2/conversations")
          .with(query: hash_including("page" => "2", "query" => '(assigned:"Unassigned")', "sortField" => "createdAt", "sortOrder" => "asc", "status" => "all"))
          .to_return(status: 200, body: page2_response.to_json)

        result = described_class.get_all_unassigned(per_page: 25, max_pages: 2)

        expect(result.length).to eq(2)
        expect(result.map { |c| c[:id] }).to eq([1, 2])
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
            { id: 1, type: "customer", source: { via: "customer" }, body: "First customer message", created_at: 10.minutes.ago.iso8601 },
            { id: 2, type: "message", source: { via: "user" }, body: "Agent reply", created_at: 5.minutes.ago.iso8601 },
            { id: 3, type: "customer", source: { via: "customer" }, body: "Second customer message", created_at: 3.minutes.ago.iso8601 }
          ]
        }
      }
    end

    let(:mock_client) { instance_double(HelpScout::ApiClient) }
    let(:conversation) { described_class.new(123) }

    before do
      # Stub the default_client class method to return our mock
      allow(described_class).to receive(:default_client).and_return(mock_client)
      allow(mock_client).to receive(:get_conversation)
        .with(123, embed: :threads)
        .and_return(conversation_data)
    end

    describe "#initialize" do
      it "sets conversation_id" do
        expect(conversation.conversation_id).to eq(123)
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
          .with(456, embed: :threads)
          .and_return({ _embedded: {} })

        conv = described_class.new(456)
        expect(conv.threads).to eq([])
      end
    end

    describe "#tags" do
      it "returns array of tag names" do
        expect(conversation.tags).to eq(["urgent", "billing"])
      end

      it "handles conversations without tags" do
        allow(mock_client).to receive(:get_conversation)
          .with(456, embed: :threads)
          .and_return({ id: 456 })

        conv = described_class.new(456)
        expect(conv.tags).to eq([])
      end
    end

    describe "#latest_customer_thread" do
      it "returns the latest customer thread" do
        thread = conversation.latest_customer_thread

        expect(thread[:id]).to eq(3)
        expect(thread[:type]).to eq("customer")
      end

      it "returns nil when no customer threads" do
        allow(mock_client).to receive(:get_conversation)
          .with(456, embed: :threads)
          .and_return({ _embedded: { threads: [{ id: 1, type: "message", source: { via: "user" } }] } })

        conv = described_class.new(456)
        expect(conv.latest_customer_thread).to be_nil
      end
    end

    describe "#latest_agent_reply" do
      it "returns the last agent reply" do
        thread = conversation.latest_agent_reply

        expect(thread[:id]).to eq(2)
        expect(thread[:type]).to eq("message")
      end
    end

    describe "#unreplied_customer_messages" do
      it "counts customer messages before first agent reply" do
        expect(conversation.unreplied_customer_messages).to eq(1)
      end

      it "counts multiple customer messages when no agent reply yet" do
        allow(mock_client).to receive(:get_conversation)
          .with(456, embed: :threads)
          .and_return({
            _embedded: {
              threads: [
                { id: 2, type: "customer", source: { via: "customer" }, body: "Second message", created_at: 5.minutes.ago.iso8601 },
                { id: 1, type: "customer", source: { via: "customer" }, body: "First message", created_at: 10.minutes.ago.iso8601 }
              ]
            }
          })

        conv = described_class.new(456)
        expect(conv.unreplied_customer_messages).to eq(2)
      end

      it "returns zero when agent reply is most recent" do
        allow(mock_client).to receive(:get_conversation)
          .with(456, embed: :threads)
          .and_return({
            _embedded: {
              threads: [
                { id: 2, type: "message", source: { via: "user" }, body: "Agent reply", created_at: 5.minutes.ago.iso8601 },
                { id: 1, type: "customer", source: { via: "customer" }, body: "Customer message", created_at: 10.minutes.ago.iso8601 }
              ]
            }
          })

        conv = described_class.new(456)
        expect(conv.unreplied_customer_messages).to eq(0)
      end

      context "when channel_filter is email" do
        it "only counts customer messages with email type" do
          allow(mock_client).to receive(:get_conversation)
            .with(789, embed: :threads)
            .and_return({
              _embedded: {
                threads: [
                  { id: 1, type: "customer", source: { via: "customer", type: "email" }, body: "First email", created_at: 10.minutes.ago.iso8601 },
                  { id: 2, type: "customer", source: { via: "customer", type: "chat" }, body: "Chat message", created_at: 5.minutes.ago.iso8601 },
                  { id: 3, type: "customer", source: { via: "customer", type: "email" }, body: "Latest email", created_at: 3.minutes.ago.iso8601 }
                ]
              }
            })

          conv = described_class.new(789)
          # Threads are sorted oldest to newest, then reversed for processing
          # Processing order: thread 3 (email) -> thread 2 (chat, skipped) -> thread 1 (email)
          expect(conv.unreplied_customer_messages("email")).to eq(2)
        end

        it "excludes non-email customer messages" do
          allow(mock_client).to receive(:get_conversation)
            .with(790, embed: :threads)
            .and_return({
              _embedded: {
                threads: [
                  { id: 2, type: "customer", source: { via: "customer", type: "chat" }, body: "Chat message", created_at: 5.minutes.ago.iso8601 },
                  { id: 1, type: "customer", source: { via: "customer", type: "phone" }, body: "Phone message", created_at: 10.minutes.ago.iso8601 }
                ]
              }
            })

          conv = described_class.new(790)
          expect(conv.unreplied_customer_messages("email")).to eq(0)
        end

        it "stops counting when agent reply is found, even if email messages exist after" do
          allow(mock_client).to receive(:get_conversation)
            .with(791, embed: :threads)
            .and_return({
              _embedded: {
                threads: [
                  { id: 4, type: "customer", source: { via: "customer", type: "email" }, body: "Email after reply", created_at: 1.minute.ago.iso8601 },
                  { id: 3, type: "message", source: { via: "user" }, body: "Agent reply", created_at: 2.minutes.ago.iso8601 },
                  { id: 2, type: "customer", source: { via: "customer", type: "email" }, body: "Email before reply", created_at: 5.minutes.ago.iso8601 },
                  { id: 1, type: "customer", source: { via: "customer", type: "chat" }, body: "Chat message", created_at: 10.minutes.ago.iso8601 }
                ]
              }
            })

          conv = described_class.new(791)
          expect(conv.unreplied_customer_messages("email")).to eq(1)
        end

        it "returns zero when no email customer messages exist before agent reply" do
          allow(mock_client).to receive(:get_conversation)
            .with(792, embed: :threads)
            .and_return({
              _embedded: {
                threads: [
                  { id: 2, type: "message", source: { via: "user" }, body: "Agent reply", created_at: 5.minutes.ago.iso8601 },
                  { id: 1, type: "customer", source: { via: "customer", type: "chat" }, body: "Chat message", created_at: 10.minutes.ago.iso8601 }
                ]
              }
            })

          conv = described_class.new(792)
          expect(conv.unreplied_customer_messages("email")).to eq(0)
        end
      end
    end

    describe "memoization efficiency" do
      it "fetches conversation data only once for multiple operations" do
        conversation.threads
        conversation.threads.last
        conversation.latest_customer_thread
        conversation.latest_agent_reply
        conversation.unreplied_customer_messages
        conversation.tags

        expect(mock_client).to have_received(:get_conversation).once
      end
    end
  end
end
