module AsyncRequests
  class ProcessJob
    include Sidekiq::Worker

    sidekiq_options retry: 5

    def initialize(
      request_processor: AsyncRequests::Processors::RequestProcessor.new,
      logger: AsyncRequests::Utils::RequestLifecycleLogger.new
    )
      @request_processor = request_processor
      @logger = logger
    end

    def perform(async_request_id)
      record = AsyncRequest.find(async_request_id)
      return if record.cancelled? || record.completed?

      # Avoid duplicate processing when multiple jobs retry concurrently.
      begin
        will_process = record.with_lock do
          record.reload
          return false if record.cancelled? || record.completed?
          return false if record.processing?

          record.update!(status: :processing)
          @logger.processing(record: record)
          true
        end
        return unless will_process
      rescue ActiveRecord::RecordNotFound
        return
      end

      processor_result = @request_processor.process(record)

      # Mark as completed only if the request hasn't been cancelled/completed
      # while we were processing downstream work.
      record.with_lock do
        record.reload
        return if record.cancelled? || record.completed?

        record.update!(
          status: :completed,
          response: processor_result.fetch(:response),
          processed_at: Time.current
        )
        @logger.completed(record: record)
      end
    rescue ActiveRecord::RecordNotFound
      # Record was deleted; nothing to do.
    rescue StandardError => e
      # Capture failure for observability; re-raise so Sidekiq can retry.
      begin
        record.with_lock do
          record.reload
          unless record.cancelled? || record.completed?
            record.update!(
              status: :failed,
              response: { error: e.message }
            )
            @logger.failed(record: record, exception: e)
          end
        end
      rescue ActiveRecord::RecordNotFound
        # If record disappears, we just re-raise for Sidekiq retry behavior.
      end

      raise
    end
  end
end

