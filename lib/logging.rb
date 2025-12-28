# app/lib/logging.rb
module Logging
  extend ActiveSupport::Concern

  included do
    private

    def log_message(level, message, context = nil)
      formatted_context = context.blank? ? "" : " " + context.map { |key, value| "#{key}=#{value}" }.join(" ")
      Rails.logger.public_send(level, "[#{self.class.name}] #{message}#{formatted_context}")
    end
  end
end
