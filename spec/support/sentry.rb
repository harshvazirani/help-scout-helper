# frozen_string_literal: true

# Sentry test configuration
#
# This provides a clean way to test that errors are captured correctly
# without making actual API calls to Sentry.
#
# Usage:
#   describe "something", :sentry do
#     it "captures errors" do
#       # ... code that should capture error ...
#       expect_sentry_exception(MyError)
#     end
#   end

require "sentry-ruby"

# Module for Sentry test assertions
module SentryTestHelpers
  # Get all captured events
  def sentry_events
    @sentry_captured_events ||= []
  end

  # Get captured exception events only
  def sentry_error_events
    sentry_events.select { |e| e[:type] == :exception }
  end

  # Get the last captured error
  def last_sentry_error
    sentry_error_events.last
  end

  # Assert that an exception of a specific type was captured
  def expect_sentry_exception(exception_class)
    captured = sentry_error_events.map { |e| e[:exception].class }

    expect(captured).to include(exception_class),
      "Expected #{exception_class.name} to be captured by Sentry, but got: #{captured.map(&:name).inspect}"
  end

  # Assert that no exceptions were captured
  def expect_no_sentry_exceptions
    expect(sentry_error_events).to be_empty,
      "Expected no Sentry exceptions, but got: #{sentry_error_events.map { |e| e[:exception].class.name }.inspect}"
  end

  # Check if a specific exception was captured with expected context
  def sentry_captured?(exception_class, context: {})
    sentry_error_events.any? do |event|
      next false unless event[:exception].is_a?(exception_class)

      # Check extra context if provided
      extra = event[:options][:extra] || {}
      context.all? do |key, value|
        extra[key.to_s] == value || extra[key.to_sym] == value
      end
    end
  end

  private

  def setup_sentry_mocks
    @sentry_captured_events = []

    # Mock Sentry to capture events without sending
    allow(Sentry).to receive(:initialized?).and_return(true)
    allow(Sentry).to receive(:capture_exception) do |exception, **options|
      @sentry_captured_events << {
        type: :exception,
        exception: exception,
        options: options
      }
    end
    allow(Sentry).to receive(:capture_message) do |message, **options|
      @sentry_captured_events << {
        type: :message,
        message: message,
        options: options
      }
    end
  end
end

RSpec.configure do |config|
  config.include SentryTestHelpers, :sentry
  config.include SentryTestHelpers, type: :service

  # For :sentry tagged specs, setup mocks in before block (inside test lifecycle)
  config.before(:each, :sentry) do
    setup_sentry_mocks
  end

  # For service specs with sentry tests, setup mocks
  config.before(:each, type: :service) do
    # Only setup if the example or context has the :sentry tag
    if self.class.metadata[:sentry] || RSpec.current_example.metadata[:sentry]
      setup_sentry_mocks
    end
  end
end
