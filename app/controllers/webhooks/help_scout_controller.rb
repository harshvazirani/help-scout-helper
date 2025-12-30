# frozen_string_literal: true

require "base64"
require "openssl"

module Webhooks
  # Handles incoming webhooks from Help Scout with:
  # - Signature verification (HMAC-SHA1)
  # - Fast response (204 No Content) per Help Scout requirements
  #
  # Help Scout webhook requirements:
  # - Must return 200-299 for success
  # - 410 deactivates the webhook (avoid!)
  # - Failed events retry up to 10 times
  #
  # @see https://developer.helpscout.com/webhooks/
  class HelpScoutController < ApplicationController
    include ::Logging

    skip_before_action :verify_authenticity_token, raise: false

    SIGNATURE_HEADER = "X-HelpScout-Signature".freeze
    EVENT_HEADER = "X-HelpScout-Event".freeze

    def webhook_delivery
      unless valid_signature?
        log_message(:warn, "SECURITY: Invalid Signature ip=#{request.remote_ip}")
        return head :unauthorized
      end

      result = HelpScout::WebhookIngestor.new(
        request.raw_post,
        request.headers[EVENT_HEADER]
      ).call

      return head :no_content if result[:success]

      case result[:reason]
      when :invalid_payload, :invalid_json, :missing_conversation_id
        log_message(:error, "Invalid payload: #{result[:reason]}")
        head :bad_request
      else
        log_message(:error, "Webhook processing failed: #{result[:reason]}")
        head :ok # Return 200 to prevent Help Scout from retrying on unexpected errors
      end
    end

    private

    def valid_signature?
      secret = ENV["HELPSCOUT_WEBHOOK_SECRET"]
      raise ArgumentError, "Missing HELPSCOUT_WEBHOOK_SECRET" if secret.blank?

      header_signature = request.headers[SIGNATURE_HEADER]
      return false if header_signature.blank?

      digest = OpenSSL::HMAC.digest("SHA1", secret, request.raw_post)
      calculated = Base64.strict_encode64(digest)

      ActiveSupport::SecurityUtils.secure_compare(calculated, header_signature)
    end
  end
end
