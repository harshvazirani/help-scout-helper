# Help Scout Helper

A Rails API service for Help Scout integration.

## Requirements

- Ruby 3.3.5
- Bundler
- PostgreSQL 9.3 or higher
- Redis 7 or higher

**OR** use Docker and Docker Compose (recommended for development)

## Environment Variables

Create a `.env` file in the project root with the following variables:

### Required Variables

```bash
# OpenAI Configuration
# Get your API key from https://platform.openai.com/api-keys
OPENAI_API_KEY=your_openai_api_key_here

# Help Scout Configuration
# App credentials from https://secure.helpscout.net/apps/
HELPSCOUT_APP_ID=your_helpscout_app_id_here
HELPSCOUT_APP_SECRET=your_helpscout_app_secret_here

# Help Scout mailbox id
HELP_SCOUT_MAILBOX_ID=your_mailbox_id_here

# Webhook secret from Help Scout webhook configuration
HELPSCOUT_WEBHOOK_SECRET=your_webhook_secret_here
```

### Optional Variables

```bash
# Override the default LLM model (defaults to gpt-5.2)
LLM_MODEL=gpt-5.2

# Database Configuration (uses Docker/local defaults if not set)
DATABASE_NAME=help_scout_helper_development
DATABASE_USER=postgres
DATABASE_PASSWORD=postgres
DATABASE_HOST=localhost
DATABASE_PORT=5432

# Redis Configuration (uses local defaults if not set)
REDIS_URL=redis://localhost:6379/0
REDIS_CACHE_URL=redis://localhost:6379/0
REDIS_CACHE_NAMESPACE=help-scout-helper-cache

# Rails Configuration
RAILS_MAX_THREADS=5
PORT=3000

# Sentry Configuration (for error tracking in production)
SENTRY_DSN=your_sentry_dsn_here
SENTRY_TRACES_SAMPLE_RATE=0.1
```

## Setup

### Using Docker (Recommended)

1. Create a `.env` file with your credentials (see Environment Variables section above)

2. Start the services (PostgreSQL, Redis, and Rails):
   ```bash
   docker-compose up -d
   ```

3. Set up the database:
   ```bash
   docker-compose exec web bin/rails db:create db:migrate
   ```

4. The API will be available at `http://localhost:3000`

To stop the services:
```bash
docker-compose down
```

To view logs:
```bash
docker-compose logs -f web
```

### Local Setup (Without Docker)

1. Create a `.env` file with your credentials (see Environment Variables section above)

2. Install dependencies:
   ```bash
   bundle install
   ```

3. Make sure PostgreSQL is running locally, then create the database:
   ```bash
   rails db:create
   rails db:migrate
   ```

4. Start the server:
   ```bash
   rails server
   ```

The API will be available at `http://localhost:3000`

## Development

This is a Rails 8.1 API-only application. It's configured to:
- Use Rails 8.1 (latest stable)
- Use PostgreSQL as the database
- Run on Puma web server
- Skip JavaScript, views, and asset pipeline (API mode)

### Database Setup

**With Docker:**
The database is automatically set up when you run `docker-compose up`. The PostgreSQL service runs in a container and is accessible to the Rails app.

**Without Docker:**
Make sure PostgreSQL is installed and running. Then create the databases:

```bash
# Create the development and test databases
rails db:create
```

Or manually:
```bash
createdb help_scout_helper_development
createdb help_scout_helper_test
```

### Help Scout signature verification example

Use `examples/help_scout_signature_verification.rb` to reproduce the Help Scout webhook signature verification sample.
The script installs the referenced gems (Rack + OpenSSL) via Bundler inline, so you can run it standalone:

```bash
bundle exec ruby examples/help_scout_signature_verification.rb
```

## Testing

**With Docker:**
```bash
docker-compose -f docker-compose.test.yml up --abort-on-container-exit
```

**Without Docker:**
```bash
bundle exec rspec
```
Make sure Redis is running locally as well (for example via `brew services start redis`). The app reads `REDIS_URL`
from your environment and defaults to `redis://localhost:6379/0`, so no additional configuration is needed for a
standard local setup.