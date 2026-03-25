module AsyncRequests
  class CancelService
    def initialize(async_request_model: AsyncRequest, logger: AsyncRequests::Utils::RequestLifecycleLogger.new)
      @async_request_model = async_request_model
      @logger = logger
    end

    def call(async_request_id:)
      record = @async_request_model.find(async_request_id)
      record.with_lock do
        record.reload

        # Terminal outcomes: do not move cancelled/completed/failed to cancelled.
        next record if record.cancelled? || record.completed? || record.failed?

        record.update!(status: :cancelled, processing_started_at: nil, processing_lease_jid: nil)
        @logger.cancelled(record: record)
        record
      end
    rescue ActiveRecord::RecordNotFound
      raise AsyncRequests::Errors::NotFoundError, "async_request not found"
    end
  end
end

