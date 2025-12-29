# app/lib/sentry_capture.rb
module SentryCapture
  extend ActiveSupport::Concern

  included do
    private

    def capture_exception(error, context)
      if defined?(Sentry) && Sentry.initialized?
        Sentry.capture_exception(error, extra: context.merge(
          { error_class: error.class.name,
            status_code: error.respond_to?(:status_code) ? error.status_code : nil,
            log_ref: error.respond_to?(:log_ref) ? error.log_ref : nil }.compact
        ))
      end
    end
  end
end
