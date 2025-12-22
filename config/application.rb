require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module HelpScoutHelper
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Only loads a smaller set of middleware suitable for API only apps.
    # Middleware like session, flash, cookies can be added back manually.
    # Skip views, helpers and assets when generating a new resource.
    config.api_only = true

    redis_url = ENV.fetch("REDIS_URL", "redis://localhost:6379/0")
    redis_cache_url = ENV.fetch("REDIS_CACHE_URL", redis_url)
    redis_cache_namespace = ENV.fetch("REDIS_CACHE_NAMESPACE", "help-scout-helper-cache")

    config.x.redis = ActiveSupport::InheritableOptions.new(
      url: redis_url,
      cache_url: redis_cache_url,
      cache_namespace: redis_cache_namespace
    )

    # config.hosts << "unprospering-harder-jennine.ngrok-free.dev" # Allow ngrok hostnames for development. Uncomment this line if you are using ngrok.

    config.x.redis_cache_store_options = lambda do |namespace_suffix: Rails.env|
      {
        url: config.x.redis.cache_url,
        namespace: [config.x.redis.cache_namespace, namespace_suffix].compact.join(":"),
        reconnect_attempts: 1,
        error_handler: lambda do |method:, returning:, exception:|
          return if Rails.env.test?

          logger = Rails.logger || ActiveSupport::Logger.new($stdout)
          logger.error(
            "Redis cache store error method=#{method} returning=#{returning} error=#{exception.class}: #{exception.message}"
          )
        end
      }
    end
  end
end
