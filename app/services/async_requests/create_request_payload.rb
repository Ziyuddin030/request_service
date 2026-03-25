module AsyncRequests
  # Normalizes create payloads and computes the digest used for idempotency / inflight dedupe.
  class CreateRequestPayload
    def self.prepare(raw_payload)
      normalized = normalize(raw_payload)
      [ normalized, Utils::PayloadDigest.call(normalized) ]
    end

    def self.normalize(payload)
      return {} if payload.nil?

      hash = payload.respond_to?(:to_h) ? payload.to_h : payload
      hash.deep_stringify_keys
    end
  end
end
