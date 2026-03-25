module AsyncRequests
  module Processors
    class ExternalApiClient
      class DownstreamFailure < StandardError; end

      def initialize(simulated_latency_ms: ENV.fetch("ASYNC_REQUEST_SIMULATED_LATENCY_MS", "0").to_i)
        @simulated_latency_ms = simulated_latency_ms
      end

      # Simulates an external API call / heavy processing.
      # @return [Hash] response payload to persist on AsyncRequest#response
      def submit(idempotency_key:, payload:)
        simulate_latency!

        if payload["should_fail"] == true
          raise DownstreamFailure, "Downstream failure"
        end

        {
          processed: true,
          payload: payload
        }
      end

      private

      def simulate_latency!
        return if @simulated_latency_ms <= 0

        sleep(@simulated_latency_ms / 1000.0)
      end
    end
  end
end

