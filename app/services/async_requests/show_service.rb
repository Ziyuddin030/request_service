module AsyncRequests
  # Public read model for polling — omits internal digest; caps huge JSON in `response`.
  class ShowService
    MAX_RESPONSE_JSON_BYTES = 16_384

    def initialize(async_request_model: AsyncRequest)
      @async_request_model = async_request_model
    end

    # @return [Hash, nil] presentation hash, or nil when the id does not exist (caller renders 404).
    def call(async_request_id:)
      record = @async_request_model.find_by(id: async_request_id)
      return nil unless record

      present(record)
    end

    private

    def present(record)
      {
        id: record.id,
        idempotency_key: record.idempotency_key,
        status: record.status,
        payload: record.payload,
        response: safe_json_blob(record.response),
        processed_at: iso(record.processed_at),
        created_at: iso(record.created_at),
        updated_at: iso(record.updated_at),
        processing_started_at: iso(record.processing_started_at),
        failure_attempt_count: record.failure_attempt_count,
        last_error_at: iso(record.last_error_at),
        last_error_class: record.last_error_class,
        retries_exhausted_at: iso(record.retries_exhausted_at),
        may_sidekiq_retry: may_sidekiq_retry?(record)
      }
    end

    def iso(time)
      time&.iso8601
    end

    def may_sidekiq_retry?(record)
      return false unless record.failed?
      return false if record.retries_exhausted_at.present?
      return false if record.response.is_a?(Hash) && record.response["permanent"]

      true
    end

    def safe_json_blob(value)
      return nil if value.nil?

      raw = JSON.generate(value)
      if raw.bytesize > MAX_RESPONSE_JSON_BYTES
        {
          truncated: true,
          byte_size: raw.bytesize,
          preview: raw.byteslice(0, MAX_RESPONSE_JSON_BYTES)
        }
      else
        value
      end
    end
  end
end
