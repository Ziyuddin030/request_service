module AsyncRequests
  module Utils
    class RequestLifecycleLogger
      def initialize(logger: Rails.logger)
        @logger = logger
      end

      def created(record:)
        with_tags(record) do
          @logger.info("async_request.created status=#{record.status} payload_digest=#{record.payload_digest}")
        end
      end

      def replayed(record:)
        with_tags(record) do
          @logger.info("async_request.replayed status=#{record.status}")
        end
      end

      def processing(record:)
        with_tags(record) do
          @logger.info("async_request.processing")
        end
      end

      def reclaimed_stale_processing(record:)
        with_tags(record) do
          @logger.info("async_request.reclaimed_stale_processing")
        end
      end

      def completed(record:)
        with_tags(record) do
          @logger.info("async_request.completed processed_at=#{record.processed_at}")
        end
      end

      def completion_suppressed(record:, reason:)
        with_tags(record) do
          @logger.info("async_request.completion_suppressed reason=#{reason}")
        end
      end

      def failed(record:, exception:)
        with_tags(record) do
          @logger.error(
            "async_request.failed error_class=#{exception.class.name} error_message=#{exception.message}"
          )
        end
      end

      def cancelled(record:)
        with_tags(record) do
          @logger.info("async_request.cancelled")
        end
      end

      private

      def with_tags(record)
        @logger.tagged(
          "async_request_id=#{record.id}",
          "idempotency_key=#{record.idempotency_key}"
        ) do
          yield
        end
      end
    end
  end
end

