require "sidekiq/job_retry"

module AsyncRequests
  class ProcessJob
    include Sidekiq::Worker

    sidekiq_options retry: 5, queue: "async_requests"

    sidekiq_retries_exhausted do |msg, ex|
      raw_id = msg["args"].first
      id = Integer(raw_id) rescue nil
      next unless id&.positive?

      AsyncRequest.where(id: id).update_all(
        retries_exhausted_at: Time.current,
        updated_at: Time.current
      )
      Rails.logger.error(
        "[AsyncRequests::ProcessJob] sidekiq_retries_exhausted async_request_id=#{id} " \
        "error_class=#{ex.class.name} message=#{ex.message}"
      )
    end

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

      begin
        will_process = record.with_lock do
          record.reload
          return false if record.cancelled? || record.completed?

          if record.processing?
            if processing_lease_still_fresh?(record)
              next true if same_processing_lease_owner?(record)

              return false
            end

            @logger.reclaimed_stale_processing(record: record)
            record.update!(
              status: :pending,
              processing_started_at: nil,
              processing_lease_jid: nil
            )
            record.reload
          end

          return false if record.processing?

          record.update!(
            status: :processing,
            processing_started_at: Time.current,
            processing_lease_jid: jid.presence
          )
          @logger.processing(record: record)
          true
        end
        return unless will_process
      rescue ActiveRecord::RecordNotFound
        return
      end

      # Release row lock before downstream I/O; reload so cancel / other updates are visible.
      record.reload
      return if record.cancelled? || record.completed?

      processor_result = @request_processor.process(record)
      response_body = extract_processor_response!(processor_result)

      record.with_lock do
        record.reload

        if record.cancelled?
          @logger.completion_suppressed(record: record, reason: "cancelled")
          return
        end

        if record.completed?
          @logger.completion_suppressed(record: record, reason: "already_completed")
          return
        end

        record.update!(
          status: :completed,
          processing_started_at: nil,
          processing_lease_jid: nil,
          response: response_body,
          processed_at: Time.current,
          failure_attempt_count: 0,
          last_error_at: nil,
          last_error_class: nil,
          retries_exhausted_at: nil
        )
        @logger.completed(record: record)
      end
    rescue ActiveRecord::RecordNotFound
      # Record was deleted; nothing to do.
    rescue Sidekiq::JobRetry::Skip
      raise
    rescue StandardError => e
      record_missing = false
      terminal_state = false

      begin
        record.with_lock do
          record.reload

          if record.cancelled? || record.completed?
            terminal_state = true
            next
          end

          record.update!(
            status: :failed,
            processing_started_at: nil,
            processing_lease_jid: nil,
            response: failure_response_payload(e),
            last_error_at: Time.current,
            last_error_class: e.class.name,
            failure_attempt_count: record.failure_attempt_count + 1
          )
          @logger.failed(record: record, exception: e)
        end
      rescue ActiveRecord::RecordNotFound
        record_missing = true
      end

      return if terminal_state || record_missing

      raise Sidekiq::JobRetry::Skip if non_retryable_processing_error?(e)

      raise
    end

    private

    def extract_processor_response!(processor_result)
      unless processor_result.is_a?(Hash)
        raise ArgumentError, "RequestProcessor#process must return a Hash with :response"
      end

      body = processor_result[:response] || processor_result["response"]
      raise ArgumentError, "RequestProcessor#process must include :response" if body.nil?

      body
    end

    def stale_processing_cutoff
      ENV.fetch("ASYNC_REQUEST_STALE_PROCESSING_SECONDS", "1800").to_i.clamp(60, 86_400).seconds.ago
    end

    def processing_lease_still_fresh?(record)
      anchor = record.processing_started_at.presence || record.updated_at
      anchor >= stale_processing_cutoff
    end

    def same_processing_lease_owner?(record)
      jid.present? &&
        record.processing_lease_jid.present? &&
        record.processing_lease_jid == jid
    end

    def non_retryable_processing_error?(exception)
      exception.is_a?(AsyncRequests::Errors::NonRetryableProcessingError)
    end

    def failure_response_payload(exception)
      payload = { error: exception.message }
      payload[:permanent] = true if non_retryable_processing_error?(exception)
      payload
    end
  end
end
