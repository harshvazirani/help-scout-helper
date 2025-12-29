# app/lib/parsing.rb
module Parsing
  extend ActiveSupport::Concern

  included do
    private

    def standardize_json(payload)
      JSON.parse(payload, symbolize_names: true)
          .deep_transform_keys { |k| k.to_s.underscore.to_sym }
    end
  end
end
