source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1"
# Use PostgreSQL as the database for Active Record
gem "pg", "~> 1.1"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Build JSON APIs with ease [https://github.com/rails/jbuilder]
# gem "jbuilder"
# Use Redis for caching, rate limiting, and job infrastructure helpers
gem "redis", "~> 5.0"

# Use Kredis to get higher-level data types in Redis [https://github.com/rails/kredis]
# gem "kredis"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
# gem "bcrypt", "~> 3.1.7"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
# gem "image_processing", "~> 1.2"

# Use Rack CORS for handling Cross-Origin Resource Sharing (CORS), making cross-origin Ajax possible
# gem "rack-cors"

# Background job processing
gem "sidekiq"

# HTTP client for Help Scout API
gem "faraday"
gem "faraday-retry"  # Retry middleware for transient failures

# OpenAI API client
gem "ruby-openai"

# Error monitoring and alerting (free tier: 5K errors/month)
gem "sentry-ruby"
gem "sentry-rails"
gem "sentry-sidekiq"  # Capture background job errors

# Feature flags for kill switches and dry-run mode
gem "flipper"
gem "flipper-active_record"  # Store flags in database

# Safe database migrations
gem "strong_migrations"

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri windows ], require: "debug/prelude"

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false

  # Load environment variables from .env
  gem "dotenv-rails"

  gem "factory_bot_rails"
  gem "rspec-rails"
end

group :test do
  # HTTP stubbing for API tests
  gem "webmock"

  # Sidekiq job testing
  gem "rspec-sidekiq"

  # Time manipulation for deterministic tests
  gem "timecop"
end
