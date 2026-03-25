require "json"
require "net/http"
require "uri"

module AsyncRequests
  module Processors
    class ExternalApiClient
      class DownstreamFailure < StandardError; end

      MAX_SIMULATED_LATENCY_MS = 30_000
      MAX_DOWNSTREAM_BODY_SNIPPET = 512

      def initialize(
        downstream_url: ENV.fetch("ASYNC_REQUEST_DOWNSTREAM_URL", "").strip,
        open_timeout_s: ENV.fetch("ASYNC_REQUEST_DOWNSTREAM_OPEN_TIMEOUT_S", "5").to_f,
        read_timeout_s: ENV.fetch("ASYNC_REQUEST_DOWNSTREAM_READ_TIMEOUT_S", "30").to_f,
        simulated_latency_ms: ENV.fetch("ASYNC_REQUEST_SIMULATED_LATENCY_MS", "0").to_i
      )
        @downstream_url = downstream_url.presence
        @open_timeout_s = open_timeout_s.clamp(0.1, 120.0)
        @read_timeout_s = read_timeout_s.clamp(0.1, 300.0)
        raw = simulated_latency_ms
        @simulated_latency_ms = [ [ raw, MAX_SIMULATED_LATENCY_MS ].min, 0 ].max
      end

      # POSTs JSON when ASYNC_REQUEST_DOWNSTREAM_URL is set (timeouts, 4xx → non-retryable).
      # Otherwise stub mode for tests / local dev (bounded simulated latency only).
      def submit(idempotency_key:, payload:)
        if payload["permanent_failure"] == true
          raise AsyncRequests::Errors::NonRetryableProcessingError, "Permanent downstream rejection"
        end

        if payload["should_fail"] == true
          raise DownstreamFailure, "Downstream failure"
        end

        return stub_submit(idempotency_key, payload) unless @downstream_url

        http_post_json(@downstream_url, idempotency_key, payload)
      end

      private

      def stub_submit(idempotency_key, payload)
        simulate_latency_capped!
        {
          processed: true,
          payload: payload,
          mode: "stub"
        }
      end

      def simulate_latency_capped!
        return if @simulated_latency_ms <= 0

        sleep(@simulated_latency_ms / 1000.0)
      end

      def http_post_json(url, idempotency_key, payload)
        uri = URI.parse(url)
        unless uri.is_a?(URI::HTTP) || uri.is_a?(URI::HTTPS)
          raise AsyncRequests::Errors::NonRetryableProcessingError, "Invalid downstream URL"
        end

        path = uri.path
        path = "/" if path.blank?

        body = JSON.generate(payload)

        Net::HTTP.start(
          uri.host,
          uri.port,
          use_ssl: uri.scheme == "https",
          open_timeout: @open_timeout_s,
          read_timeout: @read_timeout_s,
          write_timeout: @read_timeout_s
        ) do |http|
          req = Net::HTTP::Post.new(path)
          req["Content-Type"] = "application/json"
          req["Idempotency-Key"] = idempotency_key.to_s
          req.body = body

          res = http.request(req)
          code = res.code.to_i

          if code >= 400 && code < 500
            snippet = res.body.to_s.byteslice(0, MAX_DOWNSTREAM_BODY_SNIPPET)
            raise AsyncRequests::Errors::NonRetryableProcessingError,
                  "Downstream HTTP #{code}: #{snippet}"
          end

          if code >= 500
            raise DownstreamFailure, "Downstream HTTP #{code}"
          end

          parsed =
            if res.body.present?
              JSON.parse(res.body)
            else
              {}
            end

          { processed: true, downstream_status: code, body: parsed }
        end
      rescue JSON::ParserError => e
        raise AsyncRequests::Errors::NonRetryableProcessingError,
              "Invalid JSON from downstream: #{e.message}"
      rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout,
             Errno::ECONNREFUSED, Errno::EHOSTUNREACH, SocketError => e
        raise DownstreamFailure, e.message
      end
    end
  end
end
