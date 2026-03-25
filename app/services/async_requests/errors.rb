module AsyncRequests
  module Errors
    class DuplicateIdempotencyKeyError < StandardError; end
    class NotFoundError < StandardError; end

    # Rare race: unique index fired but no inflight row (e.g. concurrent digest dedupe + fast terminal). Client should retry the same request.
    class InflightDedupeRaceError < StandardError; end

    # Raised when downstream work cannot succeed by retrying (e.g. 4xx / invalid request).
    # ProcessJob persists failure and skips Sidekiq retries.
    class NonRetryableProcessingError < StandardError; end
  end
end

