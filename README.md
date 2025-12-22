# Help Scout Helper

A Rails API service for Help Scout integration.

## Requirements

- Ruby 3.3.5
- Bundler
- PostgreSQL 9.3 or higher
- Redis 7 or higher

**OR** use Docker and Docker Compose (recommended for development)

## Setup

### Using Docker (Recommended)

1. Start the services (PostgreSQL, Redis, and Rails):
   ```bash
   docker-compose up -d
   ```

2. Set up the database:
   ```bash
   docker-compose exec web bin/rails db:create db:migrate
   ```

3. The API will be available at `http://localhost:3000`

To stop the services:
```bash
docker-compose down
```

To view logs:
```bash
docker-compose logs -f web
```

### Local Setup (Without Docker)

1. Install dependencies:
   ```bash
   bundle install
   ```

2. Make sure PostgreSQL is running locally, then create the database:
   ```bash
   rails db:create
   rails db:migrate
   ```

3. Start the server:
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
