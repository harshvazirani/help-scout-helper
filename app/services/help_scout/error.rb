# frozen_string_literal: true

module HelpScout
  # Base error class for all Help Scout API errors
  # All errors include status_code and log_ref for debugging
  class Error < StandardError
    attr_reader :status_code, :log_ref

    def initialize(message = nil, status_code: nil, log_ref: nil)
      @status_code = status_code
      @log_ref = log_ref
      super(message)
    end
  end

  class NotFoundError < Error; end
  class UnauthorizedError < Error; end
  class AccessDeniedError < Error; end         # 403: API disabled, payment issues, no access
  class ConflictError < Error; end             # 409: Entity already exists
  class PreconditionFailedError < Error; end   # 412: Request valid but conditions not met
  class ResourceLockedError < Error; end       # 423: Resource cannot be modified (limits)
  class ServerError < Error; end

  # Rate limit error with retry information
  class RateLimitError < Error
    attr_reader :retry_after

    def initialize(message = "Help Scout API rate limit exceeded", retry_after: nil, status_code: 429, log_ref: nil)
      @retry_after = retry_after
      super(message, status_code: status_code, log_ref: log_ref)
    end
  end

  # Network/connection errors (timeouts, DNS failures, etc.)
  class NetworkError < Error
    attr_reader :original_error

    def initialize(message, original_error: nil)
      @original_error = original_error
      super(message)
    end
  end
end

