class AsyncRequest < ApplicationRecord
  MAX_PAYLOAD_JSON_BYTES = 512_000

  enum :status, {
    pending: "pending",
    processing: "processing",
    completed: "completed",
    failed: "failed",
    cancelled: "cancelled"
  }

  validates :idempotency_key, presence: true, uniqueness: true
  validates :payload_digest, presence: true
  validate :payload_json_size_cap

  before_validation :set_payload_digest

  def inflight?
    pending? || processing?
  end

  private

  def set_payload_digest
    return if payload_digest.present?

    self.payload_digest = AsyncRequests::Utils::PayloadDigest.call(payload || {})
  end

  def payload_json_size_cap
    return if payload.nil?

    size = JSON.generate(payload).bytesize
    return if size <= MAX_PAYLOAD_JSON_BYTES

    errors.add(:payload, "exceeds maximum serialized size (#{MAX_PAYLOAD_JSON_BYTES} bytes)")
  end
end

