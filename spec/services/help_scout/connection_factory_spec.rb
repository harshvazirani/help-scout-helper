# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScout::ConnectionFactory do
  let(:factory) { described_class.new }

  describe "#initialize" do
    it "uses default values when not specified" do
      factory = described_class.new

      expect(factory.instance_variable_get(:@open_timeout)).to eq(10)
      expect(factory.instance_variable_get(:@read_timeout)).to eq(30)
      expect(factory.instance_variable_get(:@max_retries)).to eq(2)
      expect(factory.instance_variable_get(:@retry_interval)).to eq(0.5)
    end

    it "accepts custom configuration" do
      factory = described_class.new(
        open_timeout: 5,
        read_timeout: 15,
        max_retries: 3,
        retry_interval: 1.0
      )

      expect(factory.instance_variable_get(:@open_timeout)).to eq(5)
      expect(factory.instance_variable_get(:@read_timeout)).to eq(15)
      expect(factory.instance_variable_get(:@max_retries)).to eq(3)
      expect(factory.instance_variable_get(:@retry_interval)).to eq(1.0)
    end
  end

  describe "#build_api_connection" do
    it "returns a Faraday connection" do
      conn = factory.build_api_connection

      expect(conn).to be_a(Faraday::Connection)
    end

    it "sets the base URL" do
      conn = factory.build_api_connection

      expect(conn.url_prefix.to_s).to eq("https://api.helpscout.net/v2")
    end

    it "configures timeouts" do
      factory = described_class.new(open_timeout: 5, read_timeout: 15)
      conn = factory.build_api_connection

      expect(conn.options.open_timeout).to eq(5)
      expect(conn.options.read_timeout).to eq(15)
    end

    it "includes retry middleware" do
      conn = factory.build_api_connection

      # Check that retry middleware is in the builder
      middleware_names = conn.builder.handlers.map(&:name)
      expect(middleware_names).to include("Faraday::Retry::Middleware")
    end
  end

  describe "#build_token_connection" do
    it "returns a Faraday connection" do
      conn = factory.build_token_connection

      expect(conn).to be_a(Faraday::Connection)
    end

    it "includes url_encoded middleware for form data" do
      conn = factory.build_token_connection

      middleware_names = conn.builder.handlers.map(&:name)
      expect(middleware_names).to include("Faraday::Request::UrlEncoded")
    end

    it "includes retry middleware" do
      conn = factory.build_token_connection

      middleware_names = conn.builder.handlers.map(&:name)
      expect(middleware_names).to include("Faraday::Retry::Middleware")
    end
  end

  describe "retry configuration" do
    it "retries on configured status codes" do
      retryable = described_class::DEFAULTS[:retry_statuses]

      expect(retryable).to include(408)  # Request Timeout
      expect(retryable).to include(502)  # Bad Gateway
      expect(retryable).to include(503)  # Service Unavailable
      expect(retryable).to include(504)  # Gateway Timeout
    end

    it "does not retry 429 rate limits at connection level" do
      # 429s surface immediately as RateLimitError so callers can
      # reschedule work (e.g., retry_job wait: retry_after.seconds)
      # without blocking workers or holding connections
      retryable = described_class::DEFAULTS[:retry_statuses]

      expect(retryable).not_to include(429)
    end
  end
end

