# frozen_string_literal: true

# Sentry error monitoring configuration
# See: https://docs.sentry.io/platforms/ruby/guides/rails/
#
# Test mode: Use Sentry::TestHelper in specs to capture and assert on events
# without sending them to Sentry. See spec/support/sentry.rb

Sentry.init do |config|
  # DSN is required in production - set via SENTRY_DSN environment variable
  # In test/development, we can run without a DSN
  config.dsn = ENV["SENTRY_DSN"]

  # Environment configuration
  config.environment = Rails.env

  # Enable Sentry in production/staging, and in test for TestHelper assertions
  # In test, events are captured but not sent (see Sentry::TestHelper)
  config.enabled_environments = %w[production staging test]

  # Set traces_sample_rate for performance monitoring (0.0 to 1.0)
  # Start low in production to control costs, disable in test
  config.traces_sample_rate = Rails.env.test? ? 0.0 : ENV.fetch("SENTRY_TRACES_SAMPLE_RATE", 0.1).to_f

  # Capture 100% of errors (adjust if volume is too high)
  config.sample_rate = 1.0

  # Release tracking (helps identify which deploy introduced a bug)
  config.release = ENV["GIT_COMMIT_SHA"] || begin
    `git rev-parse HEAD`.strip
  rescue StandardError
    nil
  end

  # Breadcrumbs - automatic trail of events leading to an error
  # Disable in test to reduce noise
  config.breadcrumbs_logger = Rails.env.test? ? [] : [:active_support_logger, :http_logger]

  # Filter sensitive data before sending to Sentry
  config.before_send = lambda do |event, hint|
    # In test mode with TestHelper, always return the event for assertions
    return event if Rails.env.test?

    # Scrub sensitive headers
    if event.request&.headers
      event.request.headers.delete("Authorization")
      event.request.headers.delete("X-HelpScout-Signature")
    end

    # Don't send certain expected errors to Sentry (noise reduction)
    exception = hint[:exception]
    if exception.is_a?(HelpScout::ApiClient::NotFoundError)
      # 404s are often expected (deleted conversations)
      return nil
    end

    event
  end

  # Exclude certain exceptions from being captured
  config.excluded_exceptions += [
    "ActionController::RoutingError",  # 404 pages
    "ActiveRecord::RecordNotFound"     # Model not found
  ]

  # Background job integration (Sidekiq)
  # sentry-sidekiq gem handles this automatically if installed

  # Don't send PII by default
  config.send_default_pii = false

  # In test mode, use a dummy transport that doesn't send events
  # The TestHelper will override this with its own transport
  if Rails.env.test?
    config.transport.transport_class = Sentry::DummyTransport
  end
end
