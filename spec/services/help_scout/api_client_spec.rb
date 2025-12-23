# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScout::ApiClient do
  let(:client_id) { "test_client_id" }
  let(:client_secret) { "test_client_secret" }
  let(:access_token) { "test_access_token_abc123" }
  # Use minimal retry interval for fast tests
  let(:client) do
    described_class.new(
      client_id: client_id,
      client_secret: client_secret,
      retry_interval: 0.01  # 10ms instead of 500ms for fast tests
    )
  end

  let(:token_response) do
    {
      access_token: access_token,
      token_type: "bearer",
      expires_in: 172_800
    }.to_json
  end

  def stub_token_request
    stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
      .with(body: { grant_type: "client_credentials", client_id: client_id, client_secret: client_secret })
      .to_return(status: 200, body: token_response, headers: { "Content-Type" => "application/json" })
  end

  describe "#initialize" do
    it "raises ArgumentError when client_id is missing" do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("HELPSCOUT_APP_ID").and_return(nil)

      expect { described_class.new(client_id: nil, client_secret: client_secret) }
        .to raise_error(ArgumentError, /client_id is required/)
    end

    it "raises ArgumentError when client_secret is missing" do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("HELPSCOUT_APP_SECRET").and_return(nil)

      expect { described_class.new(client_id: client_id, client_secret: nil) }
        .to raise_error(ArgumentError, /client_secret is required/)
    end

    it "reads credentials from ENV when not provided" do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("HELPSCOUT_APP_ID").and_return("env_client_id")
      allow(ENV).to receive(:[]).with("HELPSCOUT_APP_SECRET").and_return("env_client_secret")

      stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
        .with(body: { grant_type: "client_credentials", client_id: "env_client_id", client_secret: "env_client_secret" })
        .to_return(status: 200, body: token_response, headers: { "Content-Type" => "application/json" })

      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 200, body: { id: 123 }.to_json, headers: { "Content-Type" => "application/json" })

      env_client = described_class.new
      expect { env_client.get_conversation(123) }.not_to raise_error
    end
  end

  describe "OAuth2 token management" do
    it "fetches an access token before making API requests" do
      token_stub = stub_token_request
      api_stub = stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .with(headers: { "Authorization" => "Bearer #{access_token}", "Accept" => "application/hal+json" })
        .to_return(status: 200, body: { id: 123 }.to_json)

      client.get_conversation(123)

      expect(token_stub).to have_been_requested.once
      expect(api_stub).to have_been_requested.once
    end

    it "reuses the cached token for subsequent requests" do
      token_stub = stub_token_request
      api_stub = stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 200, body: { id: 123 }.to_json)

      client.get_conversation(123)
      client.get_conversation(123)

      expect(token_stub).to have_been_requested.once
      expect(api_stub).to have_been_requested.twice
    end

    it "raises UnauthorizedError when token request fails" do
      stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
        .to_return(status: 401, body: { error: "invalid_client" }.to_json)

      expect { client.get_conversation(123) }
        .to raise_error(HelpScout::ApiClient::UnauthorizedError, /Failed to obtain Help Scout access token/)
    end
  end

  describe "#get_conversation" do
    before { stub_token_request }

    let(:conversation_response) do
      {
        id: 3178533081,
        subject: "API Test Conversation",
        status: "active",
        mailboxId: 358727,
        folderId: 8931225,
        createdAt: "2025-12-23T02:16:56Z",
        userUpdatedAt: "2025-12-23T02:16:56Z"
      }.to_json
    end

    let(:conversation_with_threads_response) do
      {
        id: 3178533081,
        subject: "API Test Conversation",
        status: "active",
        _embedded: {
          threads: [
            { id: 1, type: "customer", body: "Hello" },
            { id: 2, type: "reply", body: "Hi there!" }
          ]
        }
      }.to_json
    end

    it "returns conversation data" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/3178533081")
        .to_return(status: 200, body: conversation_response, headers: { "Content-Type" => "application/json" })

      result = client.get_conversation(3178533081)

      expect(result["id"]).to eq(3178533081)
      expect(result["subject"]).to eq("API Test Conversation")
      expect(result["status"]).to eq("active")
    end

    it "fetches conversation with embedded threads when embed: :threads is specified" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/3178533081?embed=threads")
        .to_return(status: 200, body: conversation_with_threads_response, headers: { "Content-Type" => "application/json" })

      result = client.get_conversation(3178533081, embed: :threads)

      expect(result["id"]).to eq(3178533081)
      expect(result["_embedded"]["threads"].length).to eq(2)
      expect(result["_embedded"]["threads"][0]["body"]).to eq("Hello")
    end

    it "supports multiple embed options as array" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123?embed=threads,mailboxes")
        .to_return(status: 200, body: { id: 123 }.to_json)

      result = client.get_conversation(123, embed: [:threads, :mailboxes])

      expect(result["id"]).to eq(123)
    end

    it "raises NotFoundError for missing conversations" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/999")
        .to_return(status: 404, body: { error: "not_found" }.to_json)

      expect { client.get_conversation(999) }
        .to raise_error(HelpScout::ApiClient::NotFoundError)
    end
  end

  describe "#get_conversation" do
    before { stub_token_request }

    it "delegates to get_conversation for backward compatibility" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 200, body: { id: 123 }.to_json)

      result = client.get_conversation(123)

      expect(result["id"]).to eq(123)
    end
  end

  describe "#fetch_conversation_threads" do
    before { stub_token_request }

    let(:threads_response) do
      {
        _embedded: {
          threads: [
            { id: 1, type: "customer", body: "Hello, Help Scout" },
            { id: 2, type: "reply", body: "Hi there!" }
          ]
        }
      }.to_json
    end

    it "returns threads data" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
        .to_return(status: 200, body: threads_response, headers: { "Content-Type" => "application/json" })

      result = client.fetch_conversation_threads(123)

      expect(result["_embedded"]["threads"].length).to eq(2)
      expect(result["_embedded"]["threads"][0]["body"]).to eq("Hello, Help Scout")
    end

    context "when conversation is merged/moved" do
      it "resolves 404 by calling get_conversation and retrying with new ID" do
        # Per Help Scout docs: List Threads returns 404 for merged conversations
        # and instructs client to call Get Conversation to discover the new location

        # First threads request returns 404
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 404, body: "")

        # GET conversation returns 301 with new location
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(
            status: 301,
            headers: { "Location" => "https://api.helpscout.net/v2/conversations/456" }
          )

        # Retry threads request on new ID succeeds
        retry_stub = stub_request(:get, "https://api.helpscout.net/v2/conversations/456/threads")
          .to_return(status: 200, body: threads_response)

        result = client.fetch_conversation_threads(123)

        expect(retry_stub).to have_been_requested
        expect(result["_embedded"]["threads"].length).to eq(2)
      end

      it "raises NotFoundError if conversation cannot be resolved" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 404, body: "")

        # GET conversation also returns 404 (conversation truly doesn't exist)
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 404, body: "")

        expect { client.fetch_conversation_threads(123) }
          .to raise_error(HelpScout::ApiClient::NotFoundError)
      end

      it "logs info when following merged conversation redirect" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123/threads")
          .to_return(status: 404, body: "")

        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(
            status: 301,
            headers: { "Location" => "https://api.helpscout.net/v2/conversations/456" }
          )

        stub_request(:get, "https://api.helpscout.net/v2/conversations/456/threads")
          .to_return(status: 200, body: threads_response)

        # Allow other log calls (e.g., from TokenManager)
        allow(Rails.logger).to receive(:info)
        expect(Rails.logger).to receive(:info).with(/Conversation 123 moved to 456/)

        client.fetch_conversation_threads(123)
      end
    end
  end

  describe "#list_tags" do
    before { stub_token_request }

    it "returns an array of tag names from conversation" do
      # Per Help Scout API docs, conversation tags use the "tag" field, not "name"
      conversation_response = {
        id: 123,
        subject: "Test",
        tags: [
          { id: 1, tag: "vip", color: "#929499" },
          { id: 2, tag: "priority-high", color: "#ff0000" }
        ]
      }.to_json

      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 200, body: conversation_response, headers: { "Content-Type" => "application/json" })

      result = client.list_tags(123)

      expect(result).to eq(["vip", "priority-high"])
    end

    it "returns empty array when no tags exist" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 200, body: { id: 123, tags: [] }.to_json)

      expect(client.list_tags(123)).to eq([])
    end

    it "returns empty array when tags key is missing" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 200, body: { id: 123 }.to_json)

      expect(client.list_tags(123)).to eq([])
    end

    it "handles both 'tag' and 'name' fields for backwards compatibility" do
      # Some contexts might use "name" (e.g., account-level tag list)
      conversation_response = {
        id: 123,
        tags: [
          { id: 1, name: "legacy-format" },
          { id: 2, tag: "new-format" }
        ]
      }.to_json

      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 200, body: conversation_response, headers: { "Content-Type" => "application/json" })

      result = client.list_tags(123)

      expect(result).to eq(["legacy-format", "new-format"])
    end
  end

  describe "#extract_tags_from_conversation" do
    it "extracts tags from conversation response using 'tag' field" do
      conversation = {
        "id" => 123,
        "tags" => [
          { "id" => 1, "tag" => "urgent", "color" => "#ff0000" },
          { "id" => 2, "tag" => "billing", "color" => "#00ff00" }
        ]
      }

      result = client.extract_tags_from_conversation(conversation)

      expect(result).to eq(["urgent", "billing"])
    end

    it "returns empty array when no tags" do
      expect(client.extract_tags_from_conversation({ "id" => 123 })).to eq([])
      expect(client.extract_tags_from_conversation({ "id" => 123, "tags" => [] })).to eq([])
    end
  end

  describe "#update_tags" do
    before { stub_token_request }

    it "sends tags as string array per Help Scout API docs" do
      expected_payload = { tags: ["urgent", "billing"] }

      stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
        .with(
          body: expected_payload.to_json,
          headers: { "Content-Type" => "application/json", "Authorization" => "Bearer #{access_token}" }
        )
        .to_return(status: 204, body: "")

      client.update_tags(123, ["urgent", "billing"])

      expect(stub).to have_been_requested
    end

    it "returns empty hash on successful 204 response" do
      stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
        .to_return(status: 204, body: "")

      result = client.update_tags(123, ["tag1"])

      expect(result).to eq({})
    end

    context "input validation" do
      it "raises ArgumentError when tag_names is nil" do
        expect { client.update_tags(123, nil) }.to raise_error(
          ArgumentError, /tag_names is required/
        )
      end

      it "raises ArgumentError when tag_names is not an array" do
        expect { client.update_tags(123, "single_tag") }.to raise_error(
          ArgumentError, /tag_names must be an array/
        )
      end

      it "accepts empty array to remove all tags" do
        stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .with(body: { tags: [] }.to_json)
          .to_return(status: 204, body: "")

        client.update_tags(123, [])

        expect(stub).to have_been_requested
      end
    end

    context "tag sanitization" do
      it "removes nil entries from tags" do
        stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .with(body: { tags: ["vip", "billing"] }.to_json)
          .to_return(status: 204, body: "")

        expect(Rails.logger).to receive(:warn).with(/Removed 1 blank tag/)

        client.update_tags(123, ["vip", nil, "billing"])

        expect(stub).to have_been_requested
      end

      it "removes empty string entries from tags" do
        stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .with(body: { tags: ["vip"] }.to_json)
          .to_return(status: 204, body: "")

        expect(Rails.logger).to receive(:warn).with(/Removed 2 blank tag/)

        client.update_tags(123, ["vip", "", "   "])

        expect(stub).to have_been_requested
      end

      it "removes whitespace-only entries" do
        stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .with(body: { tags: ["urgent"] }.to_json)
          .to_return(status: 204, body: "")

        expect(Rails.logger).to receive(:warn).with(/Removed 1 blank tag/)

        client.update_tags(123, ["urgent", "   "])

        expect(stub).to have_been_requested
      end

      it "handles mixed nil, blank, and valid tags" do
        stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .with(body: { tags: ["vip"] }.to_json)
          .to_return(status: 204, body: "")

        allow(Rails.logger).to receive(:warn)

        client.update_tags(123, ["vip", nil, "", "  ", "VIP"])  # VIP is duplicate of vip

        expect(stub).to have_been_requested
      end
    end

    context "tag deduplication" do
      it "deduplicates tags case-insensitively before sending" do
        # Should send only one "urgent" tag, not both
        stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .with(body: { tags: ["urgent", "billing"] }.to_json)
          .to_return(status: 204, body: "")

        allow(Rails.logger).to receive(:warn)
        client.update_tags(123, ["urgent", "URGENT", "billing"])

        expect(stub).to have_been_requested
      end

      it "preserves the first occurrence's casing" do
        stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .with(body: { tags: ["VIP", "billing"] }.to_json)
          .to_return(status: 204, body: "")

        allow(Rails.logger).to receive(:warn)
        client.update_tags(123, ["VIP", "vip", "billing"])

        expect(stub).to have_been_requested
      end

      it "strips whitespace from tags" do
        stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .with(body: { tags: ["urgent", "billing"] }.to_json)
          .to_return(status: 204, body: "")

        client.update_tags(123, [" urgent ", "billing "])

        expect(stub).to have_been_requested
      end

      it "logs a warning when duplicates are removed" do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .to_return(status: 204, body: "")

        expect(Rails.logger).to receive(:warn).with(/Removed 1 duplicate tag/)

        client.update_tags(123, ["urgent", "URGENT", "billing"])
      end
    end

    context "when conversation is merged/moved" do
      it "follows 301 redirect to update tags on new conversation" do
        # First PUT returns 404
        stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .to_return(status: 404, body: "")

        # GET to resolve new ID returns 301 with Location
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(
            status: 301,
            headers: { "Location" => "https://api.helpscout.net/v2/conversations/456" }
          )

        # Retry PUT on new ID succeeds
        retry_stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/456/tags")
          .to_return(status: 204, body: "")

        result = client.update_tags(123, ["tag1"])

        expect(retry_stub).to have_been_requested
        expect(result).to eq({})
      end

      it "raises NotFoundError if conversation cannot be resolved" do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .to_return(status: 404, body: "")

        # GET also returns 404 (conversation truly doesn't exist)
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 404, body: "")

        expect { client.update_tags(123, ["tag1"]) }
          .to raise_error(HelpScout::ApiClient::NotFoundError)
      end
    end
  end

  describe "#patch_conversation" do
    before { stub_token_request }

    it "sends single operation in correct JSON format" do
      stub = stub_request(:patch, "https://api.helpscout.net/v2/conversations/123")
        .with(
          body: { op: "replace", path: "/subject", value: "New Subject" }.to_json,
          headers: { "Content-Type" => "application/json", "Authorization" => "Bearer #{access_token}" }
        )
        .to_return(status: 204, body: "")

      client.patch_conversation(123, "replace", "/subject", "New Subject")

      expect(stub).to have_been_requested
    end

    it "accepts hash format for operation" do
      operation = { op: "replace", path: "/status", value: "closed" }

      stub = stub_request(:patch, "https://api.helpscout.net/v2/conversations/123")
        .with(body: operation.to_json)
        .to_return(status: 204, body: "")

      client.patch_conversation(123, operation)

      expect(stub).to have_been_requested
    end

    it "returns empty hash on successful 204 response" do
      stub_request(:patch, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 204, body: "")

      result = client.patch_conversation(123, "replace", "/status", "active")

      expect(result).to eq({})
    end

    it "handles operation without value (e.g., remove)" do
      stub = stub_request(:patch, "https://api.helpscout.net/v2/conversations/123")
        .with(body: { op: "remove", path: "/assignee" }.to_json)
        .to_return(status: 204, body: "")

      client.patch_conversation(123, "remove", "/assignee")

      expect(stub).to have_been_requested
    end

    context "when conversation is merged/moved" do
      it "follows 301 redirect to patch new conversation" do
        stub_request(:patch, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 404, body: "")

        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(
            status: 301,
            headers: { "Location" => "https://api.helpscout.net/v2/conversations/456" }
          )

        retry_stub = stub_request(:patch, "https://api.helpscout.net/v2/conversations/456")
          .to_return(status: 204, body: "")

        result = client.patch_conversation(123, "replace", "/subject", "New Subject")

        expect(retry_stub).to have_been_requested
        expect(result).to eq({})
      end

      it "raises NotFoundError if conversation cannot be resolved" do
        stub_request(:patch, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 404, body: "")

        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 404, body: "")

        expect { client.patch_conversation(123, "replace", "/subject", "New") }
          .to raise_error(HelpScout::ApiClient::NotFoundError)
      end
    end

    context "auto-retry on 401" do
      it "refreshes token and retries on 401" do
        token_stub = stub_token_request

        patch_stub = stub_request(:patch, "https://api.helpscout.net/v2/conversations/123")
          .to_return(
            { status: 401, body: "" },
            { status: 204, body: "" }
          )

        result = client.patch_conversation(123, "replace", "/status", "closed")

        expect(result).to eq({})
        expect(token_stub).to have_been_requested.twice
        expect(patch_stub).to have_been_requested.twice
      end
    end
  end

  describe "#list_conversations" do
    before { stub_token_request }

    let(:conversations_response) do
      {
        _embedded: {
          conversations: [
            { id: 1, subject: "Test 1", status: "active" },
            { id: 2, subject: "Test 2", status: "active" }
          ]
        },
        page: { number: 1, size: 25, totalElements: 2, totalPages: 1 }
      }.to_json
    end

    it "returns conversations list with default sorting" do
      stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?sortField=createdAt&sortOrder=desc})
        .to_return(status: 200, body: conversations_response)

      result = client.list_conversations

      expect(result["_embedded"]["conversations"].length).to eq(2)
    end

    it "filters by mailbox" do
      stub = stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*mailbox=123})
        .to_return(status: 200, body: conversations_response)

      client.list_conversations(mailbox: 123)

      expect(stub).to have_been_requested
    end

    it "filters by status" do
      stub = stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*status=active})
        .to_return(status: 200, body: conversations_response)

      client.list_conversations(status: "active")

      expect(stub).to have_been_requested
    end

    it "supports query parameter for unassigned conversations" do
      stub = stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*query=assignedTo.null})
        .to_return(status: 200, body: conversations_response)

      client.list_conversations(query: "assignedTo:null")

      expect(stub).to have_been_requested
    end

    it "supports tag filter" do
      stub = stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*tag=urgent})
        .to_return(status: 200, body: conversations_response)

      client.list_conversations(tag: "urgent")

      expect(stub).to have_been_requested
    end

    it "supports assigned_to filter" do
      stub = stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*assignedTo=123})
        .to_return(status: 200, body: conversations_response)

      client.list_conversations(assigned_to: 123)

      expect(stub).to have_been_requested
    end

    it "supports assigned_to=0 for unassigned" do
      stub = stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*assignedTo=0})
        .to_return(status: 200, body: conversations_response)

      client.list_conversations(assigned_to: 0)

      expect(stub).to have_been_requested
    end

    it "supports modified_since filter" do
      stub = stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*modifiedSince=2024-01-01T00.*00.*00Z})
        .to_return(status: 200, body: conversations_response)

      client.list_conversations(modified_since: "2024-01-01T00:00:00Z")

      expect(stub).to have_been_requested
    end

    it "supports number filter" do
      stub = stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*number=12345})
        .to_return(status: 200, body: conversations_response)

      client.list_conversations(number: 12345)

      expect(stub).to have_been_requested
    end

    it "supports custom_fields filter with id:value format" do
      stub = stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*customFieldsByIds=123:blue,456:red})
        .to_return(status: 200, body: conversations_response)

      client.list_conversations(custom_fields: { 123 => "blue", 456 => "red" })

      expect(stub).to have_been_requested
    end

    it "ignores custom_fields when not a hash" do
      stub = stub_request(:get, "https://api.helpscout.net/v2/conversations?sortField=createdAt&sortOrder=desc")
        .to_return(status: 200, body: conversations_response)

      # Passing nil should not include customFieldsByIds in the query
      client.list_conversations(custom_fields: nil)

      expect(stub).to have_been_requested
    end

    it "supports embed parameter" do
      stub = stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*embed=threads})
        .to_return(status: 200, body: conversations_response)

      client.list_conversations(embed: :threads)

      expect(stub).to have_been_requested
    end

    it "uses default sort_field=createdAt and sort_order=desc" do
      stub = stub_request(:get, "https://api.helpscout.net/v2/conversations?sortField=createdAt&sortOrder=desc")
        .to_return(status: 200, body: conversations_response)

      client.list_conversations

      expect(stub).to have_been_requested
    end

    it "allows overriding sort parameters" do
      stub = stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*sortField=modifiedAt.*sortOrder=asc})
        .to_return(status: 200, body: conversations_response)

      client.list_conversations(sort_field: "modifiedAt", sort_order: "asc")

      expect(stub).to have_been_requested
    end

    it "combines multiple filters" do
      stub = stub_request(:get, %r{https://api.helpscout.net/v2/conversations\?.*mailbox=123.*status=active})
        .to_return(status: 200, body: conversations_response)

      client.list_conversations(mailbox: 123, status: "active")

      expect(stub).to have_been_requested
    end

    it "supports pagination" do
      stub = stub_request(:get, %r{https://api\.helpscout\.net/v2/conversations\?.*page=2.*pageSize=50})
        .to_return(status: 200, body: conversations_response)

      client.list_conversations(page: 2, per_page: 50)

      expect(stub).to have_been_requested
    end
  end

  describe "#get_customer" do
    before { stub_token_request }

    let(:customer_response) do
      {
        id: 456,
        firstName: "John",
        lastName: "Doe",
        emails: [{ id: 1, value: "john@example.com" }]
      }.to_json
    end

    it "returns customer data" do
      stub_request(:get, "https://api.helpscout.net/v2/customers/456")
        .to_return(status: 200, body: customer_response)

      result = client.get_customer(456)

      expect(result["id"]).to eq(456)
      expect(result["firstName"]).to eq("John")
      expect(result["lastName"]).to eq("Doe")
    end

    it "raises NotFoundError for missing customer" do
      stub_request(:get, "https://api.helpscout.net/v2/customers/999")
        .to_return(status: 404, body: { error: "not_found" }.to_json)

      expect { client.get_customer(999) }
        .to raise_error(HelpScout::ApiClient::NotFoundError)
    end
  end

  describe "error handling" do
    before { stub_token_request }

    context "rate limiting (429)" do
      # Disable retries for rate limit tests - we want to test the error, not the retry
      let(:no_retry_client) do
        described_class.new(
          client_id: client_id,
          client_secret: client_secret,
          max_retries: 0
        )
      end

      it "raises RateLimitError on 429 response" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 429, body: { error: "rate_limit_exceeded" }.to_json)

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::ApiClient::RateLimitError)
      end

      it "includes retry_after from X-RateLimit-Retry-After header" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(
            status: 429,
            body: { error: "rate_limit_exceeded" }.to_json,
            headers: { "X-RateLimit-Retry-After" => "30" }
          )

        begin
          no_retry_client.get_conversation(123)
        rescue HelpScout::ApiClient::RateLimitError => e
          expect(e.retry_after).to eq(30)
          expect(e.status_code).to eq(429)
        end
      end

      it "sets retry_after to nil when header is missing" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 429, body: "")

        begin
          no_retry_client.get_conversation(123)
        rescue HelpScout::ApiClient::RateLimitError => e
          expect(e.retry_after).to be_nil
        end
      end
    end

    context "server errors (5xx)" do
      # Use no-retry client for error tests (503/504 are retryable)
      let(:no_retry_client) do
        described_class.new(
          client_id: client_id,
          client_secret: client_secret,
          max_retries: 0
        )
      end

      it "raises ServerError on 500 response" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 500, body: "Internal Server Error")

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::ApiClient::ServerError) do |error|
            expect(error.status_code).to eq(500)
          end
      end

      it "raises ServerError on 503 response" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 503, body: "")

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::ApiClient::ServerError) do |error|
            expect(error.status_code).to eq(503)
          end
      end

      it "raises ServerError on 504 with safe to retry indication" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 504, body: "")

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::ApiClient::ServerError, /safe to retry/) do |error|
            expect(error.status_code).to eq(504)
          end
      end
    end

    context "unauthorized (401)" do
      it "auto-retries once with fresh token on 401 API response" do
        # First token fetch succeeds
        token_stub = stub_token_request

        # First API call returns 401
        api_stub = stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(
            { status: 401, body: { error: "invalid_token" }.to_json },
            { status: 200, body: { id: 123 }.to_json }
          )

        result = client.get_conversation(123)

        expect(result["id"]).to eq(123)
        expect(token_stub).to have_been_requested.twice
        expect(api_stub).to have_been_requested.twice
      end

      it "raises UnauthorizedError after retry fails" do
        stub_token_request

        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 401, body: { error: "invalid_token" }.to_json)

        expect { client.get_conversation(123) }
          .to raise_error(HelpScout::ApiClient::UnauthorizedError) do |error|
            expect(error.status_code).to eq(401)
          end
      end
    end

    context "access denied (403)" do
      it "raises AccessDeniedError when API is disabled" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(
            status: 403,
            body: { message: "API not enabled", logRef: "abc-123" }.to_json
          )

        expect { client.get_conversation(123) }
          .to raise_error(HelpScout::ApiClient::AccessDeniedError) do |error|
            expect(error.status_code).to eq(403)
            expect(error.log_ref).to eq("abc-123")
            expect(error.message).to include("API not enabled")
          end
      end

      it "raises AccessDeniedError when payment is missing" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 403, body: { message: "Payment missing" }.to_json)

        expect { client.get_conversation(123) }
          .to raise_error(HelpScout::ApiClient::AccessDeniedError, /Payment missing/)
      end
    end

    context "conflict (409)" do
      it "raises ConflictError when entity already exists" do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .to_return(
            status: 409,
            body: { message: "Tag already exists" }.to_json
          )

        expect { client.update_tags(123, ["duplicate-tag"]) }
          .to raise_error(HelpScout::ApiClient::ConflictError) do |error|
            expect(error.status_code).to eq(409)
          end
      end
    end

    context "precondition failed (412)" do
      it "raises PreconditionFailedError" do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .to_return(status: 412, body: { message: "Precondition failed" }.to_json)

        expect { client.update_tags(123, ["tag"]) }
          .to raise_error(HelpScout::ApiClient::PreconditionFailedError) do |error|
            expect(error.status_code).to eq(412)
          end
      end
    end

    context "resource locked (423)" do
      it "raises ResourceLockedError when limits reached" do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .to_return(
            status: 423,
            body: { message: "Customer has too many conversations" }.to_json
          )

        expect { client.update_tags(123, ["tag"]) }
          .to raise_error(HelpScout::ApiClient::ResourceLockedError) do |error|
            expect(error.status_code).to eq(423)
            expect(error.message).to include("too many conversations")
          end
      end
    end

    context "bad request (400)" do
      it "raises Error with structured error details" do
        error_response = {
          logRef: "64bb72b4-0a92-11e8-ba89-0ed5f89f718b",
          message: "Bad request",
          _embedded: {
            errors: [
              { path: "subject", message: "may not be empty", source: "JSON" },
              { path: "status", message: "Expected one of these: 'active', 'spam'", rejectedValue: "Wrong" }
            ]
          }
        }

        stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .to_return(status: 400, body: error_response.to_json)

        expect { client.update_tags(123, []) }
          .to raise_error(HelpScout::ApiClient::Error) do |error|
            expect(error.status_code).to eq(400)
            expect(error.log_ref).to eq("64bb72b4-0a92-11e8-ba89-0ed5f89f718b")
            expect(error.message).to include("subject")
            expect(error.message).to include("may not be empty")
          end
      end
    end

    context "payload too large (413)" do
      it "raises Error for oversized payloads" do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .to_return(status: 413, body: "")

        expect { client.update_tags(123, ["tag"]) }
          .to raise_error(HelpScout::ApiClient::Error, /Payload too large/i) do |error|
            expect(error.status_code).to eq(413)
          end
      end
    end

    context "network errors" do
      # Use a no-retry client for network error tests to avoid retry interference
      let(:no_retry_client) do
        described_class.new(
          client_id: client_id,
          client_secret: client_secret,
          max_retries: 0
        )
      end

      it "raises NetworkError on timeout" do
        # WebMock's to_timeout raises Faraday::ConnectionFailed with "execution expired"
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_timeout

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::ApiClient::NetworkError) do |error|
            expect(error.original_error).to be_a(Faraday::Error)
          end
      end

      it "raises NetworkError on connection failure" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_raise(Faraday::ConnectionFailed.new("Connection refused"))

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::ApiClient::NetworkError, /connection failed/) do |error|
            expect(error.original_error).to be_a(Faraday::ConnectionFailed)
          end
      end

      it "raises NetworkError on token request timeout" do
        # Token request also uses no-retry for this test
        stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
          .to_timeout

        # Need a fresh client without cached token
        fresh_client = described_class.new(
          client_id: client_id,
          client_secret: client_secret,
          max_retries: 0
        )

        expect { fresh_client.get_conversation(123) }
          .to raise_error(HelpScout::ApiClient::NetworkError)
      end

      it "raises NetworkError with Faraday::TimeoutError" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_raise(Faraday::TimeoutError.new("Request timed out"))

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::ApiClient::NetworkError, /timed out/) do |error|
            expect(error.original_error).to be_a(Faraday::TimeoutError)
          end
      end
    end

    it "raises generic Error for unexpected status codes" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 418, body: { error: "I'm a teapot" }.to_json)

      expect { client.get_conversation(123) }
        .to raise_error(HelpScout::ApiClient::Error, /teapot/) do |error|
          expect(error.status_code).to eq(418)
        end
    end

    it "handles malformed JSON responses gracefully" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 200, body: "not json at all")

      result = client.get_conversation(123)
      expect(result).to eq({})
    end
  end

  describe "301 redirect handling for GET requests" do
    before { stub_token_request }

    it "follows 301 redirect when fetching conversation" do
      # First request returns 301 with Location
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(
          status: 301,
          headers: { "Location" => "https://api.helpscout.net/v2/conversations/456" }
        )

      # Second request to new ID succeeds
      stub_request(:get, "https://api.helpscout.net/v2/conversations/456")
        .to_return(status: 200, body: { id: 456, subject: "Merged conversation" }.to_json)

      result = client.get_conversation(123)

      expect(result["id"]).to eq(456)
      expect(result["subject"]).to eq("Merged conversation")
    end

    it "follows 301 redirect with embed parameter preserved" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123?embed=threads")
        .to_return(
          status: 301,
          headers: { "Location" => "https://api.helpscout.net/v2/conversations/456" }
        )

      stub_request(:get, "https://api.helpscout.net/v2/conversations/456?embed=threads")
        .to_return(
          status: 200,
          body: { id: 456, _embedded: { threads: [{ id: 1 }] } }.to_json
        )

      result = client.get_conversation(123, embed: :threads)

      expect(result["id"]).to eq(456)
      expect(result["_embedded"]["threads"].length).to eq(1)
    end
  end

  describe "timeout configuration" do
    it "accepts custom timeout values" do
      custom_client = described_class.new(
        client_id: client_id,
        client_secret: client_secret,
        open_timeout: 5,
        read_timeout: 15
      )

      expect(custom_client).to be_a(described_class)
    end
  end

  describe "Sentry error capture", :sentry, type: :service do
    before { stub_token_request }

    # Use no-retry client for Sentry tests to avoid retry delays
    let(:no_retry_client) do
      described_class.new(
        client_id: client_id,
        client_secret: client_secret,
        max_retries: 0
      )
    end

    it "captures 403 AccessDeniedError to Sentry" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 403, body: { message: "API disabled" }.to_json)

      expect { no_retry_client.get_conversation(123) }
        .to raise_error(HelpScout::ApiClient::AccessDeniedError)

      expect_sentry_exception(HelpScout::ApiClient::AccessDeniedError)
    end

    it "captures 500 ServerError to Sentry" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 500, body: "")

      expect { no_retry_client.get_conversation(123) }
        .to raise_error(HelpScout::ApiClient::ServerError)

      expect_sentry_exception(HelpScout::ApiClient::ServerError)
    end

    it "captures NetworkError to Sentry" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_raise(Faraday::ConnectionFailed.new("Connection refused"))

      expect { no_retry_client.get_conversation(123) }
        .to raise_error(HelpScout::ApiClient::NetworkError)

      expect_sentry_exception(HelpScout::ApiClient::NetworkError)
    end

    it "does NOT capture 404 NotFoundError to Sentry" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 404, body: "")

      expect { no_retry_client.get_conversation(123) }
        .to raise_error(HelpScout::ApiClient::NotFoundError)

      expect_no_sentry_exceptions
    end

    it "does NOT capture 429 RateLimitError to Sentry" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 429, body: "")

      expect { no_retry_client.get_conversation(123) }
        .to raise_error(HelpScout::ApiClient::RateLimitError)

      expect_no_sentry_exceptions
    end

    it "includes context in Sentry capture" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 500, body: { logRef: "abc-123" }.to_json)

      expect { no_retry_client.get_conversation(123) }.to raise_error(HelpScout::ApiClient::ServerError)

      event = last_sentry_error
      expect(event).not_to be_nil
      expect(event[:options][:extra][:conversation_id]).to eq(123)
      expect(event[:options][:extra][:operation]).to eq("get_conversation")
      expect(event[:options][:extra][:status_code]).to eq(500)
      expect(event[:options][:extra][:log_ref]).to eq("abc-123")
    end
  end

  describe "faraday-retry integration" do
    before { stub_token_request }

    it "retries on 503 and succeeds on second attempt" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(
          { status: 503, body: "" },
          { status: 200, body: { id: 123 }.to_json }
        )

      result = client.get_conversation(123)

      expect(result["id"]).to eq(123)
    end

    it "retries on connection failure and succeeds on second attempt" do
      call_count = 0
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return do |_request|
          call_count += 1
          if call_count == 1
            raise Faraday::ConnectionFailed, "Connection refused"
          else
            { status: 200, body: { id: 123 }.to_json }
          end
        end

      result = client.get_conversation(123)

      expect(result["id"]).to eq(123)
      expect(call_count).to eq(2)
    end

    it "respects max_retries configuration" do
      no_retry_client = described_class.new(
        client_id: client_id,
        client_secret: client_secret,
        max_retries: 0
      )

      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 503, body: "")

      expect { no_retry_client.get_conversation(123) }
        .to raise_error(HelpScout::ApiClient::ServerError)
    end

    it "gives up after max retries exceeded" do
      # Default is 2 retries, so 3 attempts total
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 503, body: "").times(3)

      expect { client.get_conversation(123) }
        .to raise_error(HelpScout::ApiClient::ServerError)
    end
  end
end

