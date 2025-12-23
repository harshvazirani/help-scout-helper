# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpScout::ResponseHandler do
  let(:handler) { described_class.new }

  def mock_response(status:, body: nil, headers: {})
    instance_double(
      Faraday::Response,
      status: status,
      body: body.is_a?(Hash) ? body.to_json : body,
      headers: headers
    )
  end

  describe "#handle" do
    context "with success responses" do
      it "returns parsed body for 200" do
        response = mock_response(status: 200, body: { id: 123, subject: "Test" })

        result = handler.handle(response)

        expect(result["id"]).to eq(123)
        expect(result["subject"]).to eq("Test")
      end

      it "returns parsed body for 201" do
        response = mock_response(status: 201, body: { id: 456 })

        result = handler.handle(response)

        expect(result["id"]).to eq(456)
      end

      it "returns empty hash for 204" do
        response = mock_response(status: 204, body: nil)

        result = handler.handle(response)

        expect(result).to eq({})
      end
    end

    context "with error responses" do
      it "raises NotFoundError for 404" do
        response = mock_response(status: 404, body: { message: "Not found" })

        expect { handler.handle(response) }
          .to raise_error(HelpScout::NotFoundError) do |error|
            expect(error.status_code).to eq(404)
          end
      end

      it "raises UnauthorizedError for 401" do
        response = mock_response(status: 401, body: { error: "invalid_token" })

        expect { handler.handle(response) }
          .to raise_error(HelpScout::UnauthorizedError) do |error|
            expect(error.status_code).to eq(401)
          end
      end

      it "raises AccessDeniedError for 403" do
        response = mock_response(status: 403, body: { message: "API disabled" })

        expect { handler.handle(response) }
          .to raise_error(HelpScout::AccessDeniedError) do |error|
            expect(error.status_code).to eq(403)
          end
      end

      it "raises ConflictError for 409" do
        response = mock_response(status: 409, body: { message: "Already exists" })

        expect { handler.handle(response) }
          .to raise_error(HelpScout::ConflictError) do |error|
            expect(error.status_code).to eq(409)
          end
      end

      it "raises PreconditionFailedError for 412" do
        response = mock_response(status: 412, body: {})

        expect { handler.handle(response) }
          .to raise_error(HelpScout::PreconditionFailedError) do |error|
            expect(error.status_code).to eq(412)
          end
      end

      it "raises ResourceLockedError for 423" do
        response = mock_response(status: 423, body: { message: "Locked" })

        expect { handler.handle(response) }
          .to raise_error(HelpScout::ResourceLockedError) do |error|
            expect(error.status_code).to eq(423)
          end
      end

      it "raises RateLimitError for 429 with retry_after" do
        response = mock_response(
          status: 429,
          body: {},
          headers: { "X-RateLimit-Retry-After" => "30" }
        )

        expect { handler.handle(response) }
          .to raise_error(HelpScout::RateLimitError) do |error|
            expect(error.status_code).to eq(429)
            expect(error.retry_after).to eq(30)
          end
      end

      it "raises ServerError for 500" do
        response = mock_response(status: 500, body: {})

        expect { handler.handle(response) }
          .to raise_error(HelpScout::ServerError) do |error|
            expect(error.status_code).to eq(500)
          end
      end

      it "raises ServerError for 503" do
        response = mock_response(status: 503, body: {})

        expect { handler.handle(response) }
          .to raise_error(HelpScout::ServerError) do |error|
            expect(error.status_code).to eq(503)
          end
      end

      it "raises ServerError for 504" do
        response = mock_response(status: 504, body: {})

        expect { handler.handle(response) }
          .to raise_error(HelpScout::ServerError) do |error|
            expect(error.status_code).to eq(504)
            expect(error.message).to include("safe to retry")
          end
      end

      it "raises generic Error for unknown status codes" do
        response = mock_response(status: 418, body: { message: "I'm a teapot" })

        expect { handler.handle(response) }
          .to raise_error(HelpScout::Error) do |error|
            expect(error.status_code).to eq(418)
          end
      end
    end

    context "with structured error responses" do
      it "extracts error details from _embedded.errors" do
        error_body = {
          logRef: "abc-123",
          message: "Bad request",
          _embedded: {
            errors: [
              { path: "subject", message: "may not be empty" },
              { path: "status", message: "invalid value", rejectedValue: "Wrong" }
            ]
          }
        }
        response = mock_response(status: 400, body: error_body)

        expect { handler.handle(response) }
          .to raise_error(HelpScout::Error) do |error|
            expect(error.message).to include("subject")
            expect(error.message).to include("may not be empty")
            expect(error.message).to include("Wrong")
            expect(error.log_ref).to eq("abc-123")
          end
      end
    end

    context "with context" do
      it "logs context with errors" do
        response = mock_response(status: 500, body: {})
        context = { conversation_id: 123, operation: "update_tags" }

        expect(Rails.logger).to receive(:error).with(/conversation_id=123/)

        expect { handler.handle(response, context: context) }
          .to raise_error(HelpScout::ServerError)
      end
    end
  end

  describe "#parse_json" do
    it "parses valid JSON" do
      result = handler.parse_json('{"key": "value"}')
      expect(result).to eq({ "key" => "value" })
    end

    it "returns empty hash for nil" do
      expect(handler.parse_json(nil)).to eq({})
    end

    it "returns empty hash for blank string" do
      expect(handler.parse_json("")).to eq({})
    end

    it "returns empty hash for invalid JSON" do
      expect(handler.parse_json("not json")).to eq({})
    end
  end
end

