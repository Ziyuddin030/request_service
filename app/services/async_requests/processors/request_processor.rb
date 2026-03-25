module AsyncRequests
  module Processors
    class RequestProcessor
      def process(async_request)
        payload = async_request.payload || {}

        if payload["should_fail"] == true
          raise "Downstream failure"
        end

        # Simulate downstream response.
        {
          processed: true,
          payload: payload
        }
      end
    end
  end
end

