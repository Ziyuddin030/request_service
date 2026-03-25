module AsyncRequests
  module Errors
    class DuplicateIdempotencyKeyError < StandardError; end
    class NotFoundError < StandardError; end
  end
end

