module AsyncRequests
  class CreateService
    def initialize(async_request_model: AsyncRequest, processor_job: AsyncRequests::ProcessJob)
      @async_request_model = async_request_model
      @processor_job = processor_job
    end

    def call(idempotency_key:, payload:)
      record = @async_request_model.create!(idempotency_key:, payload:, status: :pending)
      @processor_job.perform_async(record.id)

      {
        status: :accepted,
        data: { id: record.id, status: record.status }
      }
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

