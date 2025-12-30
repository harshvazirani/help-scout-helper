# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScout::TokenManager do
  let(:client_id) { "test_client_id" }
  let(:client_secret) { "test_client_secret" }
  let(:access_token) { "test_access_token_abc123" }
  let(:mock_redis) { instance_double(Redis) }

  before do
    stub_const("ENV", ENV.to_hash.merge("HELPSCOUT_APP_ID" => client_id, "HELPSCOUT_APP_SECRET" => client_secret))
    allow(Redis).to receive(:new).and_return(mock_redis)
  end

  let(:manager) { described_class.new }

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
      stub_const("ENV", ENV.to_hash.except("HELPSCOUT_APP_ID"))

      expect { described_class.new }
        .to raise_error(ArgumentError, /client_id is required/)
    end

    it "raises ArgumentError when client_secret is missing" do
      stub_const("ENV", ENV.to_hash.except("HELPSCOUT_APP_SECRET"))

      expect { described_class.new }
        .to raise_error(ArgumentError, /client_secret is required/)
    end

    it "accepts valid credentials" do
      expect { described_class.new }
        .not_to raise_error
    end
  end

  describe "#access_token" do
    it "fetches a new token when none is cached in Redis" do
      allow(mock_redis).to receive(:get).with(described_class::REDIS_TOKEN_KEY).and_return(nil)
      # TTL = 172800 - 300 = 172500
      allow(mock_redis).to receive(:setex).with(described_class::REDIS_TOKEN_KEY, 172_500, access_token)
      token_stub = stub_token_request

      token = manager.access_token

      expect(token).to eq(access_token)
      expect(token_stub).to have_been_requested.once
      expect(mock_redis).to have_received(:setex).with(described_class::REDIS_TOKEN_KEY, 172_500, access_token)
    end

    it "returns cached token from Redis without fetching" do
      allow(mock_redis).to receive(:get).with(described_class::REDIS_TOKEN_KEY).and_return(access_token)
      token_stub = stub_token_request

      token = manager.access_token

      expect(token).to eq(access_token)
      expect(token_stub).not_to have_been_requested
    end

    it "fetches new token when Redis returns empty string" do
      allow(mock_redis).to receive(:get).with(described_class::REDIS_TOKEN_KEY).and_return("")
      allow(mock_redis).to receive(:setex)
      token_stub = stub_token_request

      token = manager.access_token

      expect(token).to eq(access_token)
      expect(token_stub).to have_been_requested.once
    end

    it "uses minimum TTL of 60 seconds for very short expires_in" do
      short_expiry_response = {
        access_token: access_token,
        token_type: "bearer",
        expires_in: 100  # 100 - 300 buffer would be negative, so should use 60
      }.to_json

      allow(mock_redis).to receive(:get).with(described_class::REDIS_TOKEN_KEY).and_return(nil)
      allow(mock_redis).to receive(:setex)
      stub_token_request(body: short_expiry_response)

      manager.access_token

      expect(mock_redis).to have_received(:setex).with(described_class::REDIS_TOKEN_KEY, 60, access_token)
    end

    it "raises UnauthorizedError when token request fails" do
      allow(mock_redis).to receive(:get).with(described_class::REDIS_TOKEN_KEY).and_return(nil)
      stub_token_request(status: 401, body: { error: "invalid_client" }.to_json)

      expect { manager.access_token }
        .to raise_error(HelpScout::UnauthorizedError, /Auth failed/)
    end

    it "raises NetworkError on timeout" do
      allow(mock_redis).to receive(:get).with(described_class::REDIS_TOKEN_KEY).and_return(nil)
      stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
        .to_timeout

      expect { manager.access_token }
        .to raise_error(HelpScout::NetworkError)
    end

    it "raises NetworkError on connection failure" do
      allow(mock_redis).to receive(:get).with(described_class::REDIS_TOKEN_KEY).and_return(nil)
      stub_request(:post, "https://api.helpscout.net/v2/oauth2/token")
        .to_raise(Faraday::ConnectionFailed.new("Connection refused"))

      expect { manager.access_token }
        .to raise_error(HelpScout::NetworkError, /Token request failed/i)
    end
  end

  describe "#invalidate!" do
    it "deletes the token from Redis" do
      allow(mock_redis).to receive(:del).with(described_class::REDIS_TOKEN_KEY)

      manager.invalidate!

      expect(mock_redis).to have_received(:del).with(described_class::REDIS_TOKEN_KEY)
    end
  end

  describe "thread safety" do
    it "uses mutex to prevent concurrent token operations" do
      expect(manager.instance_variable_get(:@mutex)).to be_a(Mutex)
    end
  end

  describe "TTL calculation" do
    it "applies 5-minute (300 second) buffer to token expiry" do
      allow(mock_redis).to receive(:get).with(described_class::REDIS_TOKEN_KEY).and_return(nil)
      allow(mock_redis).to receive(:setex)
      stub_token_request

      manager.access_token

      # expires_in is 172800, minus 300 second buffer = 172500
      expect(mock_redis).to have_received(:setex).with(described_class::REDIS_TOKEN_KEY, 172_500, access_token)
    end
  end
end
