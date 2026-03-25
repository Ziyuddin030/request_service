module AsyncRequests
  module Processors
    class RequestProcessor
      def initialize(external_client: AsyncRequests::Processors::ExternalApiClient.new)
        @external_client = external_client
      end

      # Single responsibility: transform an AsyncRequest into a downstream result.
      # @return [Hash] structured processor response
      def process(async_request)
        payload = async_request.payload || {}

        {
          ok: true,
          response: @external_client.submit(idempotency_key: async_request.idempotency_key, payload: payload)
        }
      end
    end
  end
end

