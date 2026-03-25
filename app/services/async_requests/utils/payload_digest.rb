require "digest"
require "json"

module AsyncRequests
  module Utils
    class PayloadDigest
      class << self
        def call(payload)
          normalized = deep_normalize(payload || {})
          Digest::SHA256.hexdigest(JSON.generate(normalized))
        end

        private

        def deep_normalize(value)
          case value
          when Hash
            value.to_h.transform_keys(&:to_s).sort_by { |k, _| k }.to_h.transform_values { |v| deep_normalize(v) }
          when Array
            value.map { |v| deep_normalize(v) }
          else
            value
          end
        end
      end
    end
  end
end

