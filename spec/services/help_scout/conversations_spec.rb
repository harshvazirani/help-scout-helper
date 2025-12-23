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

    describe ".list" do
      it "returns array of conversations with default sorting" do
        stub_token_request
        stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?sortField=createdAt&sortOrder=desc})
          .to_return(status: 200, body: conversations_list_response.to_json)

        result = described_class.list

        expect(result.length).to eq(2)
        expect(result[0]["subject"]).to eq("Test 1")
      end

      it "filters by mailbox" do
        stub_token_request
        stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*mailbox=123})
          .to_return(status: 200, body: conversations_list_response.to_json)

        result = described_class.list(mailbox: 123)

        expect(result).to be_an(Array)
      end

      it "filters by status" do
        stub_token_request
        stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*status=active})
          .to_return(status: 200, body: conversations_list_response.to_json)

        result = described_class.list(status: "active")

        expect(result).to be_an(Array)
      end

      it "filters by tag" do
        stub_token_request
        stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*tag=urgent})
          .to_return(status: 200, body: conversations_list_response.to_json)

        result = described_class.list(tag: "urgent")

        expect(result).to be_an(Array)
      end

      it "filters by assigned_to" do
        stub_token_request
        stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*assignedTo=123})
          .to_return(status: 200, body: conversations_list_response.to_json)

        result = described_class.list(assigned_to: 123)

        expect(result).to be_an(Array)
      end

      it "filters by modified_since" do
        stub_token_request
        stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*modifiedSince=})
          .to_return(status: 200, body: conversations_list_response.to_json)

        result = described_class.list(modified_since: "2024-01-01T00:00:00Z")

        expect(result).to be_an(Array)
      end

      it "allows custom sort order" do
        stub_token_request
        stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*sortField=modifiedAt.*sortOrder=asc})
          .to_return(status: 200, body: conversations_list_response.to_json)

        result = described_class.list(sort_field: "modifiedAt", sort_order: "asc")

        expect(result).to be_an(Array)
      end
    end

    describe ".unassigned" do
      it "returns unassigned conversations using assignedTo=0 parameter" do
        stub_token_request
        stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*assignedTo=0.*status=all})
          .to_return(status: 200, body: conversations_list_response.to_json)

        result = described_class.unassigned

        expect(result.length).to eq(2)
      end

      it "supports mailbox filter" do
        stub_token_request
        stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*assignedTo=0.*mailbox=123})
          .to_return(status: 200, body: conversations_list_response.to_json)

        result = described_class.unassigned(mailbox: 123)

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

        stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*assignedTo=0.*})
          .to_return(
            { status: 200, body: page1_response.to_json },
            { status: 200, body: page2_response.to_json }
          )

        result = described_class.get_all_unassigned

        expect(result.length).to eq(4)
        expect(result.map { |c| c["id"] }).to eq([1, 2, 3, 4])
      end

      it "returns single page when only one page exists" do
        stub_token_request

        single_page_response = {
          "_embedded" => { "conversations" => [{ "id" => 1 }] },
          "page" => { "number" => 1, "totalPages" => 1, "totalElements" => 1 }
        }

        stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*assignedTo=0.*})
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

        result = described_class.get(123)

        expect(result["id"]).to eq(123)
        expect(result["subject"]).to eq("Test")
      end

      it "supports embed option" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123?embed=threads")
          .to_return(status: 200, body: { id: 123, _embedded: { threads: [] } }.to_json)

        result = described_class.get(123, embed: :threads)

        expect(result["_embedded"]["threads"]).to eq([])
      end
    end

    describe ".get_with_threads" do
      it "fetches conversation with embedded threads" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123?embed=threads")
          .to_return(
            status: 200,
            body: { id: 123, _embedded: { threads: [{ id: 1, body: "Hello" }] } }.to_json
          )

        result = described_class.get_with_threads(123)

        expect(result["_embedded"]["threads"].length).to eq(1)
      end
    end

    describe ".tags" do
      it "returns array of tag names" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(
            status: 200,
            body: { id: 123, tags: [{ id: 1, tag: "urgent" }, { id: 2, tag: "billing" }] }.to_json
          )

        result = described_class.tags(123)

        expect(result).to eq(["urgent", "billing"])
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

    describe ".patch" do
      it "applies single patch operation" do
        stub_token_request
        stub_request(:patch, "https://api.helpscout.net/v2/conversations/123")
          .with(body: { op: "replace", path: "/subject", value: "New Subject" }.to_json)
          .to_return(status: 204, body: "")

        result = described_class.patch(123, "replace", "/subject", "New Subject")

        expect(result).to eq({})
      end

      it "accepts hash format for operation" do
        stub_token_request
        operation = { op: "replace", path: "/status", value: "closed" }

        stub_request(:patch, "https://api.helpscout.net/v2/conversations/123")
          .with(body: operation.to_json)
          .to_return(status: 204, body: "")

        result = described_class.patch(123, operation)

        expect(result).to eq({})
      end
    end

    describe ".update" do
      it "updates a single field using patch" do
        stub_token_request
        stub_request(:patch, "https://api.helpscout.net/v2/conversations/123")
          .with(body: { op: "replace", path: "/status", value: "closed" }.to_json)
          .to_return(status: 204, body: "")

        result = described_class.update(123, :status, "closed")

        expect(result).to eq({})
      end

      it "handles field names with leading slash" do
        stub_token_request
        stub_request(:patch, "https://api.helpscout.net/v2/conversations/123")
          .with(body: { op: "replace", path: "/subject", value: "New" }.to_json)
          .to_return(status: 204, body: "")

        result = described_class.update(123, "/subject", "New")

        expect(result).to eq({})
      end
    end

    describe ".get_customer" do
      it "fetches customer by ID" do
        stub_token_request
        customer_response = { id: 456, firstName: "John", lastName: "Doe" }
        stub_request(:get, "https://api.helpscout.net/v2/customers/456")
          .to_return(status: 200, body: customer_response.to_json, headers: { "Content-Type" => "application/json" })

        result = described_class.get_customer(456)

        expect(result["id"]).to eq(456)
        expect(result["firstName"]).to eq("John")
      end
    end
  end

  describe "instance methods" do
    subject(:conversations) { described_class.new(mock_client) }

    describe "#list" do
      it "delegates to client and extracts conversations" do
        expect(mock_client).to receive(:list_conversations).with(
          mailbox: nil, status: nil, folder: nil, query: nil,
          tag: nil, assigned_to: nil, modified_since: nil, number: nil,
          custom_fields: nil, embed: nil,
          page: 1, per_page: 25, sort_field: "createdAt", sort_order: "desc"
        ).and_return(conversations_list_response)

        result = conversations.list

        expect(result.length).to eq(2)
      end

      it "passes filter options" do
        expect(mock_client).to receive(:list_conversations).with(
          mailbox: 123, status: "active", folder: nil, query: nil,
          tag: nil, assigned_to: nil, modified_since: nil, number: nil,
          custom_fields: nil, embed: nil,
          page: 1, per_page: 25, sort_field: "createdAt", sort_order: "desc"
        ).and_return(conversations_list_response)

        conversations.list(mailbox: 123, status: "active")
      end

      it "passes all documented filters" do
        expect(mock_client).to receive(:list_conversations).with(
          mailbox: 123, status: "active", folder: 456, query: "tag:urgent",
          tag: "billing", assigned_to: 789, modified_since: "2024-01-01T00:00:00Z", number: 12345,
          custom_fields: { 1 => "value1", 2 => "value2" }, embed: :threads,
          page: 2, per_page: 50, sort_field: "modifiedAt", sort_order: "asc"
        ).and_return(conversations_list_response)

        conversations.list(
          mailbox: 123, status: "active", folder: 456, query: "tag:urgent",
          tag: "billing", assigned_to: 789, modified_since: "2024-01-01T00:00:00Z", number: 12345,
          custom_fields: { 1 => "value1", 2 => "value2" }, embed: :threads,
          page: 2, per_page: 50, sort_field: "modifiedAt", sort_order: "asc"
        )
      end
    end

    describe "#unassigned" do
      it "filters by assigned_to=0" do
        expect(mock_client).to receive(:list_conversations).with(
          mailbox: nil, status: "all", folder: nil, query: nil,
          tag: nil, assigned_to: 0, modified_since: nil, number: nil,
          custom_fields: nil, embed: nil,
          page: 1, per_page: 25, sort_field: "createdAt", sort_order: "desc"
        ).and_return(conversations_list_response)

        result = conversations.unassigned

        expect(result.length).to eq(2)
      end
    end

    describe "#get_all_unassigned" do
      it "fetches all pages of unassigned conversations" do
        page1_response = {
          "_embedded" => { "conversations" => [{ "id" => 1 }, { "id" => 2 }] },
          "page" => { "number" => 1, "totalPages" => 2, "totalElements" => 4 }
        }
        page2_response = {
          "_embedded" => { "conversations" => [{ "id" => 3 }, { "id" => 4 }] },
          "page" => { "number" => 2, "totalPages" => 2, "totalElements" => 4 }
        }

        expect(mock_client).to receive(:list_conversations)
          .with(hash_including(assigned_to: 0, page: 1))
          .and_return(page1_response)
        expect(mock_client).to receive(:list_conversations)
          .with(hash_including(assigned_to: 0, page: 2))
          .and_return(page2_response)

        result = conversations.get_all_unassigned

        expect(result.length).to eq(4)
        expect(result.map { |c| c["id"] }).to eq([1, 2, 3, 4])
      end
    end

    describe "#get" do
      it "delegates to client" do
        expect(mock_client).to receive(:get_conversation).with(123, embed: nil).and_return({ "id" => 123 })

        result = conversations.get(123)

        expect(result["id"]).to eq(123)
      end

      it "passes embed option" do
        expect(mock_client).to receive(:get_conversation).with(123, embed: :threads).and_return({})

        conversations.get(123, embed: :threads)
      end
    end

    describe "#get_with_threads" do
      it "calls get with embed: :threads" do
        expect(mock_client).to receive(:get_conversation).with(123, embed: :threads).and_return({})

        conversations.get_with_threads(123)
      end
    end

    describe "#tags" do
      it "delegates to client list_tags" do
        expect(mock_client).to receive(:list_tags).with(123).and_return(["tag1", "tag2"])

        result = conversations.tags(123)

        expect(result).to eq(["tag1", "tag2"])
      end
    end

    describe "#update_tags" do
      it "delegates to client update_tags" do
        expect(mock_client).to receive(:update_tags).with(123, ["new-tag"]).and_return({})

        result = conversations.update_tags(123, ["new-tag"])

        expect(result).to eq({})
      end
    end

    describe "#patch" do
      it "delegates single operation to client" do
        expect(mock_client).to receive(:patch_conversation).with(123, "replace", "/subject", "New").and_return({})

        conversations.patch(123, "replace", "/subject", "New")
      end

      it "delegates hash operation to client" do
        operation = { op: "replace", path: "/subject", value: "New" }
        expect(mock_client).to receive(:patch_conversation).with(123, operation, nil, nil).and_return({})

        conversations.patch(123, operation)
      end
    end

    describe "#update" do
      it "calls patch with replace operation" do
        expect(mock_client).to receive(:patch_conversation).with(123, "replace", "/status", "closed").and_return({})

        conversations.update(123, :status, "closed")
      end
    end

    describe "#get_customer" do
      it "delegates to client get_customer" do
        customer_data = { "id" => 456, "firstName" => "John" }
        expect(mock_client).to receive(:get_customer).with(456).and_return(customer_data)

        result = conversations.get_customer(456)

        expect(result).to eq(customer_data)
      end
    end
  end
end

