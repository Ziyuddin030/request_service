module AsyncRequests
  class CreateService
    def initialize(async_request_model: AsyncRequest)
      @async_request_model = async_request_model
    end

    def call(idempotency_key:, payload:)
      # Fast-path check; the DB unique index is the source of truth for races.
      raise AsyncRequests::Errors::DuplicateIdempotencyKeyError, "idempotency_key already exists" if @async_request_model.exists?(idempotency_key:)

      @async_request_model.create!(idempotency_key:, payload:, status: :pending)
    rescue ActiveRecord::RecordNotUnique
      raise AsyncRequests::Errors::DuplicateIdempotencyKeyError, "idempotency_key already exists"
    rescue ActiveRecord::RecordInvalid => e
      if e.record.errors.details[:idempotency_key]&.any? { |d| d[:error] == :taken }
        raise AsyncRequests::Errors::DuplicateIdempotencyKeyError, "idempotency_key already exists"
      end

      raise
    end
  end
end

