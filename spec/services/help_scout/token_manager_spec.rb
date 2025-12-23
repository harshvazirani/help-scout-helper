# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScout::TokenManager do
  let(:client_id) { "test_client_id" }
  let(:client_secret) { "test_client_secret" }
  let(:access_token) { "test_access_token_abc123" }
  let(:manager) { described_class.new(client_id: client_id, client_secret: client_secret) }

  let(:token_response) do
    {
      access_token: access_token,
      token_type: "bearer",
      expires_in: 172_800
    }.to_json
  end

  def stub_token_request(status: 200, body: nil)
    stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
      .with(body: { grant_type: "client_credentials", client_id: client_id, client_secret: client_secret })
      .to_return(status: status, body: body || token_response, headers: { "Content-Type" => "application/json" })
  end

  describe "#initialize" do
    it "raises ArgumentError when client_id is missing" do
      expect { described_class.new(client_id: nil, client_secret: client_secret) }
        .to raise_error(ArgumentError, /client_id is required/)
    end

    it "raises ArgumentError when client_secret is missing" do
      expect { described_class.new(client_id: client_id, client_secret: nil) }
        .to raise_error(ArgumentError, /client_secret is required/)
    end

    it "accepts valid credentials" do
      expect { described_class.new(client_id: client_id, client_secret: client_secret) }
        .not_to raise_error
    end
  end

  describe "#access_token" do
    it "fetches a new token when none is cached" do
      token_stub = stub_token_request

      token = manager.access_token

      expect(token).to eq(access_token)
      expect(token_stub).to have_been_requested.once
    end

    it "returns cached token on subsequent calls" do
      token_stub = stub_token_request

      manager.access_token
      manager.access_token
      manager.access_token

      expect(token_stub).to have_been_requested.once
    end

    it "refreshes token when expired" do
      # Token expires in 1 second (minus 5 min buffer = already expired)
      short_expiry_response = {
        access_token: access_token,
        token_type: "bearer",
        expires_in: 1
      }.to_json

      token_stub = stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
        .to_return(
          { status: 200, body: short_expiry_response },
          { status: 200, body: token_response }
        )

      manager.access_token
      manager.access_token  # Should fetch again because expired

      expect(token_stub).to have_been_requested.twice
    end

    it "raises UnauthorizedError when token request fails" do
      stub_token_request(status: 401, body: { error: "invalid_client" }.to_json)

      expect { manager.access_token }
        .to raise_error(HelpScout::UnauthorizedError, /Failed to obtain/)
    end

    it "raises NetworkError on timeout" do
      stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
        .to_timeout

      expect { manager.access_token }
        .to raise_error(HelpScout::NetworkError)
    end

    it "raises NetworkError on connection failure" do
      stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
        .to_raise(Faraday::ConnectionFailed.new("Connection refused"))

      expect { manager.access_token }
        .to raise_error(HelpScout::NetworkError, /connection failed/i)
    end
  end

  describe "#invalidate!" do
    it "forces token refresh on next access" do
      token_stub = stub_token_request

      manager.access_token
      manager.invalidate!
      manager.access_token

      expect(token_stub).to have_been_requested.twice
    end
  end

  describe "#token_valid?" do
    it "returns false when no token is cached" do
      expect(manager.token_valid?).to be false
    end

    it "returns true after fetching token" do
      stub_token_request

      manager.access_token

      expect(manager.token_valid?).to be true
    end

    it "returns false after invalidation" do
      stub_token_request

      manager.access_token
      manager.invalidate!

      expect(manager.token_valid?).to be false
    end
  end

  describe "thread safety" do
    it "uses mutex to prevent concurrent token fetches" do
      stub_token_request

      # Verify the manager has a mutex
      expect(manager.instance_variable_get(:@mutex)).to be_a(Mutex)
    end
  end

  describe "expiry buffer" do
    it "applies 5-minute buffer to token expiry" do
      stub_token_request

      manager.access_token
      expires_at = manager.instance_variable_get(:@token_expires_at)

      # expires_in is 172800 (2 days), minus 5 min buffer
      expected_expiry = Time.current + 172_800.seconds - 5.minutes
      expect(expires_at).to be_within(1.second).of(expected_expiry)
    end
  end
end

