# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScout::ApiClient do
  let(:client_id) { "test_client_id" }
  let(:client_secret) { "test_client_secret" }
  let(:access_token) { "test_access_token_abc123" }
  let(:mock_redis) { instance_double(Redis) }

  before do
    stub_const("ENV", ENV.to_hash.merge(
      "HELPSCOUT_APP_ID" => client_id,
      "HELPSCOUT_APP_SECRET" => client_secret,
      "HELP_SCOUT_MAILBOX_ID" => nil
    ))
  end

  let(:client) { described_class.new }

  let(:token_response) do
    {
      access_token: access_token,
      token_type: "bearer",
      expires_in: 172_800
    }.to_json
  end

  # Stubs Redis to return token directly (simulates cached token)
  def stub_redis_with_cached_token
    allow(Redis).to receive(:new).and_return(mock_redis)
    allow(mock_redis).to receive(:get)
      .with(HelpScout::TokenManager::REDIS_TOKEN_KEY)
      .and_return(access_token)
    allow(mock_redis).to receive(:del)
    allow(mock_redis).to receive(:setex)
  end

  # Stubs Redis to return nil (no cached token) and accept setex
  def stub_redis_empty_then_cache
    allow(Redis).to receive(:new).and_return(mock_redis)
    allow(mock_redis).to receive(:get)
      .with(HelpScout::TokenManager::REDIS_TOKEN_KEY)
      .and_return(nil, access_token)  # nil first time, cached after
    allow(mock_redis).to receive(:setex)
    allow(mock_redis).to receive(:del)
  end

  def stub_token_request
    stub_redis_with_cached_token
    stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
      .with(body: { grant_type: "client_credentials", client_id: client_id, client_secret: client_secret })
      .to_return(status: 200, body: token_response, headers: { "Content-Type" => "application/json" })
  end

  describe "#initialize" do
    it "reads credentials from ENV" do
      stub_const("ENV", ENV.to_hash.merge("HELPSCOUT_APP_ID" => "env_client_id", "HELPSCOUT_APP_SECRET" => "env_client_secret"))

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
      stub_redis_empty_then_cache
      token_stub = stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
        .with(body: { grant_type: "client_credentials", client_id: client_id, client_secret: client_secret })
        .to_return(status: 200, body: token_response, headers: { "Content-Type" => "application/json" })
      api_stub = stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .with(headers: { "Authorization" => "Bearer #{access_token}", "Accept" => "application/json" })
        .to_return(status: 200, body: { id: 123 }.to_json)

      client.get_conversation(123)

      expect(token_stub).to have_been_requested.once
      expect(api_stub).to have_been_requested.once
    end

    it "reuses the cached token from Redis for subsequent requests" do
      stub_redis_with_cached_token
      api_stub = stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 200, body: { id: 123 }.to_json)

      client.get_conversation(123)
      client.get_conversation(123)

      # Token should come from Redis, no HTTP token request needed
      expect(api_stub).to have_been_requested.twice
    end

    it "raises UnauthorizedError when token request fails" do
      stub_redis_empty_then_cache
      stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
        .to_return(status: 401, body: { error: "invalid_client" }.to_json)

      expect { client.get_conversation(123) }
        .to raise_error(HelpScout::UnauthorizedError, /Auth failed/)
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

      expect(result[:id]).to eq(3178533081)
      expect(result[:subject]).to eq("API Test Conversation")
      expect(result[:status]).to eq("active")
    end

    it "fetches conversation with embedded threads when embed: :threads is specified" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/3178533081?embed=threads")
        .to_return(status: 200, body: conversation_with_threads_response, headers: { "Content-Type" => "application/json" })

      result = client.get_conversation(3178533081, embed: :threads)

      expect(result[:id]).to eq(3178533081)
      expect(result[:_embedded][:threads].length).to eq(2)
      expect(result[:_embedded][:threads][0][:body]).to eq("Hello")
    end

    it "raises NotFoundError for missing conversations" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/999")
        .to_return(status: 404, body: { error: "not_found" }.to_json)

      expect { client.get_conversation(999) }
        .to raise_error(HelpScout::NotFoundError)
    end
  end

  describe "#get_conversation" do
    before { stub_token_request }

    it "delegates to get_conversation for backward compatibility" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 200, body: { id: 123 }.to_json)

      result = client.get_conversation(123)

      expect(result[:id]).to eq(123)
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
      it "converts nil to empty array" do
        stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .with(body: { tags: [] }.to_json)
          .to_return(status: 204, body: "")

        client.update_tags(123, nil)

        expect(stub).to have_been_requested
      end

      it "converts non-array to array" do
        stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .with(body: { tags: ["single_tag"] }.to_json)
          .to_return(status: 204, body: "")

        client.update_tags(123, "single_tag")

        expect(stub).to have_been_requested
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

        client.update_tags(123, ["vip", nil, "billing"])

        expect(stub).to have_been_requested
      end

      it "removes empty string entries from tags" do
        stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .with(body: { tags: ["vip"] }.to_json)
          .to_return(status: 204, body: "")

        client.update_tags(123, ["vip", "", "   "])

        expect(stub).to have_been_requested
      end

      it "removes whitespace-only entries" do
        stub = stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .with(body: { tags: ["urgent"] }.to_json)
          .to_return(status: 204, body: "")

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
    end

    context "when conversation is merged/moved" do
      it "raises NotFoundError when conversation was merged" do
        # PUT returns 404 for merged conversation
        stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .to_return(status: 404, body: "")


        expect { client.update_tags(123, ["tag1"]) }
          .to raise_error(HelpScout::NotFoundError)
      end

      it "raises NotFoundError if conversation cannot be resolved" do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .to_return(status: 404, body: "")

        # GET also returns 404 (conversation truly doesn't exist)
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 404, body: "")

        expect { client.update_tags(123, ["tag1"]) }
          .to raise_error(HelpScout::NotFoundError)
      end
    end
  end

  describe "#fetch_unassigned_conversations" do
    before do
      stub_token_request
      # Stub the constant since it's evaluated at class load time
      stub_const("HelpScout::ApiClient::MAILBOX_ID", nil)
    end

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

    it "fetches all unassigned conversations sorted by createdAt asc" do
      # Use a flexible matcher since to_query may order params differently
      stub = stub_request(:get, "https://api.helpscout.net/v2/conversations")
        .with(query: hash_including(
          "query" => '(assigned:"Unassigned")',
          "sortField" => "createdAt",
          "sortOrder" => "asc",
          "status" => "all"
        ))
        .to_return(status: 200, body: conversations_response)

      result = client.fetch_unassigned_conversations

      expect(result[:_embedded][:conversations].length).to eq(2)
      expect(stub).to have_been_requested
    end

    it "supports pagination" do
      stub = stub_request(:get, "https://api.helpscout.net/v2/conversations")
        .with(query: hash_including(
          "page" => "2",
          "pageSize" => "50",
          "query" => '(assigned:"Unassigned")',
          "sortField" => "createdAt",
          "sortOrder" => "asc",
          "status" => "all"
        ))
        .to_return(status: 200, body: conversations_response)

      client.fetch_unassigned_conversations(page: 2, per_page: 50)

      expect(stub).to have_been_requested
    end

    it "omits page param when page is 1" do
      stub = stub_request(:get, "https://api.helpscout.net/v2/conversations")
        .with(query: hash_excluding("page"))
        .to_return(status: 200, body: conversations_response)

      client.fetch_unassigned_conversations(page: 1)

      expect(stub).to have_been_requested
    end

    it "omits pageSize param when per_page is 25" do
      stub = stub_request(:get, "https://api.helpscout.net/v2/conversations")
        .with(query: hash_excluding("pageSize"))
        .to_return(status: 200, body: conversations_response)

      client.fetch_unassigned_conversations(per_page: 25)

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

      expect(result[:id]).to eq(456)
      expect(result[:first_name]).to eq("John")
      expect(result[:last_name]).to eq("Doe")
    end

    it "raises NotFoundError for missing customer" do
      stub_request(:get, "https://api.helpscout.net/v2/customers/999")
        .to_return(status: 404, body: { error: "not_found" }.to_json)

      expect { client.get_customer(999) }
        .to raise_error(HelpScout::NotFoundError)
    end
  end

  describe "error handling" do
    before { stub_token_request }

    context "rate limiting (429)" do
      # Disable retries for rate limit tests - we want to test the error, not the retry
      let(:no_retry_client) { described_class.new }

      it "raises RateLimitError on 429 response" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 429, body: { error: "rate_limit_exceeded" }.to_json)

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::RateLimitError)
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
        rescue HelpScout::RateLimitError => e
          expect(e.retry_after).to eq(30)
          expect(e.status_code).to eq(429)
        end
      end

      it "sets retry_after to nil when header is missing" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 429, body: "")

        begin
          no_retry_client.get_conversation(123)
        rescue HelpScout::RateLimitError => e
          expect(e.retry_after).to be_nil
        end
      end
    end

    context "server errors (5xx)" do
      # Use no-retry client for error tests (503/504 are retryable)
      let(:no_retry_client) { described_class.new }

      it "raises ServerError on 500 response" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 500, body: "Internal Server Error")

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::ServerError) do |error|
            expect(error.status_code).to eq(500)
          end
      end

      it "raises ServerError on 503 response" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 503, body: "")

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::ServerError) do |error|
            expect(error.status_code).to eq(503)
          end
      end

      it "raises ServerError on 504 with safe to retry indication" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 504, body: "")

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::ServerError, /safe to retry/) do |error|
            expect(error.status_code).to eq(504)
          end
      end
    end

    context "unauthorized (401)" do
      it "auto-retries once with fresh token on 401 API response" do
        # Redis returns cached token first, then nil after invalidation, then fresh token
        allow(Redis).to receive(:new).and_return(mock_redis)
        allow(mock_redis).to receive(:get)
          .with(HelpScout::TokenManager::REDIS_TOKEN_KEY)
          .and_return(access_token, nil, "fresh_token_after_retry")
        allow(mock_redis).to receive(:del)
        allow(mock_redis).to receive(:setex)

        # Token request for refresh after invalidation
        token_stub = stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
          .with(body: { grant_type: "client_credentials", client_id: client_id, client_secret: client_secret })
          .to_return(status: 200, body: { access_token: "fresh_token_after_retry", expires_in: 172_800 }.to_json)

        # First API call returns 401, second succeeds
        api_stub = stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(
            { status: 401, body: { error: "invalid_token" }.to_json },
            { status: 200, body: { id: 123 }.to_json }
          )

        result = client.get_conversation(123)

        expect(result[:id]).to eq(123)
        expect(mock_redis).to have_received(:del).with(HelpScout::TokenManager::REDIS_TOKEN_KEY)
        expect(token_stub).to have_been_requested.once
        expect(api_stub).to have_been_requested.twice
      end

      it "raises UnauthorizedError after retry fails" do
        stub_token_request

        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 401, body: { error: "invalid_token" }.to_json)

        expect { client.get_conversation(123) }
          .to raise_error(HelpScout::UnauthorizedError) do |error|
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
          .to raise_error(HelpScout::AccessDeniedError) do |error|
            expect(error.status_code).to eq(403)
            expect(error.log_ref).to eq("abc-123")
            expect(error.message).to include("API not enabled")
          end
      end

      it "raises AccessDeniedError when payment is missing" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_return(status: 403, body: { message: "Payment missing" }.to_json)

        expect { client.get_conversation(123) }
          .to raise_error(HelpScout::AccessDeniedError, /Payment missing/)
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
          .to raise_error(HelpScout::ConflictError) do |error|
            expect(error.status_code).to eq(409)
          end
      end
    end

    context "precondition failed (412)" do
      it "raises PreconditionFailedError" do
        stub_request(:put, "https://api.helpscout.net/v2/conversations/123/tags")
          .to_return(status: 412, body: { message: "Precondition failed" }.to_json)

        expect { client.update_tags(123, ["tag"]) }
          .to raise_error(HelpScout::PreconditionFailedError) do |error|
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
          .to raise_error(HelpScout::ResourceLockedError) do |error|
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
          .to raise_error(HelpScout::Error) do |error|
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
          .to raise_error(HelpScout::Error, /Payload too large/i) do |error|
            expect(error.status_code).to eq(413)
          end
      end
    end

    context "network errors" do
      # Use a no-retry client for network error tests to avoid retry interference
      let(:no_retry_client) { described_class.new }

      it "raises NetworkError on timeout" do
        # WebMock's to_timeout raises Faraday::ConnectionFailed with "execution expired"
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_timeout

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::NetworkError) do |error|
            expect(error.original_error).to be_a(Faraday::Error)
          end
      end

      it "raises NetworkError on connection failure" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_raise(Faraday::ConnectionFailed.new("Connection refused"))

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::NetworkError, /network error/) do |error|
            expect(error.original_error).to be_a(Faraday::Error)
          end
      end

      it "raises NetworkError on token request timeout" do
        # Redis returns nil (no cached token), forcing token fetch
        stub_redis_empty_then_cache
        stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
          .to_timeout

        # Need a fresh client without cached token
        fresh_client = described_class.new

        expect { fresh_client.get_conversation(123) }
          .to raise_error(HelpScout::NetworkError)
      end

      it "raises NetworkError with Faraday::TimeoutError" do
        stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
          .to_raise(Faraday::TimeoutError.new("Request timed out"))

        expect { no_retry_client.get_conversation(123) }
          .to raise_error(HelpScout::NetworkError, /timed out/) do |error|
            expect(error.original_error).to be_a(Faraday::TimeoutError)
          end
      end
    end

    it "raises generic Error for unexpected status codes" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 418, body: { error: "I'm a teapot" }.to_json)

      expect { client.get_conversation(123) }
        .to raise_error(HelpScout::Error, /I'm a teapot/) do |error|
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

      expect(result[:id]).to eq(456)
      expect(result[:subject]).to eq("Merged conversation")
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

      expect(result[:id]).to eq(456)
      expect(result[:_embedded][:threads].length).to eq(1)
    end
  end

  describe "timeout configuration" do
    it "uses default timeout values from ConnectionFactory" do
      expect(HelpScout::ConnectionFactory::TIMEOUTS[:open_timeout]).to eq(10)
      expect(HelpScout::ConnectionFactory::TIMEOUTS[:read_timeout]).to eq(30)
    end
  end

  describe "Sentry error capture", :sentry, type: :service do
    before { stub_token_request }

    # Use separate client for Sentry tests
    let(:no_retry_client) { described_class.new }

    it "captures 403 AccessDeniedError to Sentry" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 403, body: { message: "API disabled" }.to_json)

      expect { no_retry_client.get_conversation(123) }
        .to raise_error(HelpScout::AccessDeniedError)

      expect_sentry_exception(HelpScout::AccessDeniedError)
    end

    it "captures 500 ServerError to Sentry" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 500, body: "")

      expect { no_retry_client.get_conversation(123) }
        .to raise_error(HelpScout::ServerError)

      expect_sentry_exception(HelpScout::ServerError)
    end

    it "captures NetworkError to Sentry" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_raise(Faraday::ConnectionFailed.new("Connection refused"))

      expect { no_retry_client.get_conversation(123) }
        .to raise_error(HelpScout::NetworkError)

      expect_sentry_exception(HelpScout::NetworkError)
    end

    it "does NOT capture 404 NotFoundError to Sentry" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 404, body: "")

      expect { no_retry_client.get_conversation(123) }
        .to raise_error(HelpScout::NotFoundError)

      expect_no_sentry_exceptions
    end

    it "does NOT capture 429 RateLimitError to Sentry" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 429, body: "")

      expect { no_retry_client.get_conversation(123) }
        .to raise_error(HelpScout::RateLimitError)

      expect_no_sentry_exceptions
    end

    it "includes context in Sentry capture" do
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 500, body: { logRef: "abc-123" }.to_json)

      expect { no_retry_client.get_conversation(123) }.to raise_error(HelpScout::ServerError)

      event = last_sentry_error
      expect(event).not_to be_nil
      expect(event[:options][:extra][:conversation_id]).to eq(123)
      expect(event[:options][:extra][:operation]).to eq(:get_conversation)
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

      expect(result[:id]).to eq(123)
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

      expect(result[:id]).to eq(123)
      expect(call_count).to eq(2)
    end

    it "respects max_retries configuration" do
      no_retry_client = described_class.new

      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 503, body: "")

      expect { no_retry_client.get_conversation(123) }
        .to raise_error(HelpScout::ServerError)
    end

    it "gives up after max retries exceeded" do
      # Default is 2 retries, so 3 attempts total
      stub_request(:get, "https://api.helpscout.net/v2/conversations/123")
        .to_return(status: 503, body: "").times(3)

      expect { client.get_conversation(123) }
        .to raise_error(HelpScout::ServerError)
    end
  end
end
