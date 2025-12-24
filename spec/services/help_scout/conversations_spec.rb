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
        stub_request(:get, "https://api.helpscout.net/v2/conversations?assignedTo=0&sortField=createdAt&sortOrder=asc&status=active")
          .to_return(status: 200, body: conversations_list_response.to_json)

        result = described_class.unassigned

        expect(result.length).to eq(2)
        expect(result[0]["subject"]).to eq("Test 1")
      end

      it "supports pagination" do
        stub_token_request
        stub_request(:get, "https://api.helpscout.net/v2/conversations?assignedTo=0&page=2&pageSize=50&sortField=createdAt&sortOrder=asc&status=active")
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

        stub_request(:get, "https://api.helpscout.net/v2/conversations?assignedTo=0&pageSize=50&sortField=createdAt&sortOrder=asc&status=active")
          .to_return(status: 200, body: page1_response.to_json)
        stub_request(:get, "https://api.helpscout.net/v2/conversations?assignedTo=0&page=2&pageSize=50&sortField=createdAt&sortOrder=asc&status=active")
          .to_return(status: 200, body: page2_response.to_json)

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

        stub_request(:get, "https://api.helpscout.net/v2/conversations?assignedTo=0&pageSize=50&sortField=createdAt&sortOrder=asc&status=active")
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
end

