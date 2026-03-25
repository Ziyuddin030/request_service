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
      normalized_payload = normalize_payload(payload)
      payload_digest = payload_digest_for(normalized_payload)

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

      existing_inflight = find_duplicate_inflight_by_payload_digest!(payload_digest)
      duplicate_response(existing_inflight)
    rescue ActiveRecord::RecordInvalid => e
      if taken_idempotency_key?(e)
        existing_by_key = @async_request_model.find_by!(idempotency_key:)
        duplicate_response_by_key(existing_by_key, payload_digest)
      else
        raise
      end
    end

    private

    def normalize_payload(payload)
      return {} if payload.nil?

      hash = payload.respond_to?(:to_h) ? payload.to_h : payload
      hash.deep_stringify_keys
    end

    def payload_digest_for(normalized_payload)
      AsyncRequests::Utils::PayloadDigest.call(normalized_payload)
    end

    def find_duplicate_inflight_by_payload_digest(payload_digest)
      @async_request_model.find_by(payload_digest:, status: %i[pending processing])
    end

    def find_duplicate_inflight_by_payload_digest!(payload_digest)
      @async_request_model.find_by!(payload_digest:, status: %i[pending processing])
    end

    def taken_idempotency_key?(record_invalid_exception)
      record_invalid_exception.record.errors.details[:idempotency_key]&.any? { |d| d[:error] == :taken }
    end

    def duplicate_response_by_key(existing_by_key, payload_digest)
      unless existing_by_key.payload_digest == payload_digest
        raise AsyncRequests::Errors::DuplicateIdempotencyKeyError,
              "idempotency_key already exists with a different payload"
      end

      @logger.replayed(record: existing_by_key)
      # If the same idempotency_key is replayed after failure, enqueue again
      # so Sidekiq can retry processing the existing record.
      enqueue_processor(existing_by_key) if existing_by_key.failed?

      duplicate_response(existing_by_key)
    end

    def duplicate_response(existing)
      @logger.replayed(record: existing)
      { status: :accepted, data: { id: existing.id, status: existing.status } }
    end

    def enqueue_processor(record)
      @processor_job.perform_async(record.id)
    end
  end
end

