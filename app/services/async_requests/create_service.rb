module AsyncRequests
  class CreateService
    def initialize(
      async_request_model: AsyncRequest,
      processor_job: AsyncRequests::ProcessJob,
      logger: AsyncRequests::Utils::RequestLifecycleLogger.new
    )
      @async_request_model = async_request_model
      @processor_job = processor_job
      @logger = logger
    end

    def call(idempotency_key:, payload:)
      normalized_payload, payload_digest = AsyncRequests::CreateRequestPayload.prepare(payload)

      existing_by_key = @async_request_model.find_by(idempotency_key:)
      return duplicate_response_by_key(existing_by_key, payload_digest) if existing_by_key

      existing_inflight = find_duplicate_inflight_by_payload_digest(payload_digest)
      return duplicate_response(existing_inflight) if existing_inflight

      record = @async_request_model.create!(idempotency_key:, payload: normalized_payload, status: :pending)
      enqueue_processor(record)
      @logger.created(record: record)

      { status: :accepted, data: { id: record.id, status: record.status } }
    rescue ActiveRecord::RecordNotUnique
      existing_by_key = @async_request_model.find_by(idempotency_key:)
      return duplicate_response_by_key(existing_by_key, payload_digest) if existing_by_key

      existing_inflight = find_duplicate_inflight_by_payload_digest(payload_digest)
      return duplicate_response(existing_inflight) if existing_inflight

      raise AsyncRequests::Errors::InflightDedupeRaceError,
            "Concurrent create race; retry with the same idempotency_key"
    rescue ActiveRecord::RecordInvalid => e
      if taken_idempotency_key?(e)
        existing_by_key = @async_request_model.find_by!(idempotency_key:)
        duplicate_response_by_key(existing_by_key, payload_digest)
      else
        raise
      end
    end

    private

    def find_duplicate_inflight_by_payload_digest(payload_digest)
      @async_request_model.find_by(payload_digest:, status: %i[pending processing])
    end

    def taken_idempotency_key?(record_invalid_exception)
      record_invalid_exception.record.errors.details[:idempotency_key]&.any? { |d| d[:error] == :taken }
    end

    def duplicate_response_by_key(existing_by_key, payload_digest)
      unless existing_by_key.payload_digest == payload_digest
        raise AsyncRequests::Errors::DuplicateIdempotencyKeyError,
              "idempotency_key already exists with a different payload"
      end

      # Replay after failure: enqueue here; pending replays rely on duplicate_response only.
      enqueue_processor(existing_by_key) if existing_by_key.failed?

      duplicate_response(existing_by_key)
    end

    def duplicate_response(existing)
      @logger.replayed(record: existing)
      # If we dedupe to an existing in-flight request, ensure a job exists.
      # This prevents getting stuck with a `pending` row if the first enqueue failed.
      enqueue_processor(existing) if existing.pending?
      { status: :accepted, data: { id: existing.id, status: existing.status } }
    end

    def enqueue_processor(record)
      @processor_job.perform_async(record.id)
    rescue StandardError => e
      Rails.logger.error(
        "[AsyncRequests::CreateService] enqueue_failed async_request_id=#{record.id} " \
        "error_class=#{e.class.name} message=#{e.message}"
      )
      raise
    end
  end
end

