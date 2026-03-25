class AsyncRequest < ApplicationRecord
  enum :status, {
    pending: "pending",
    processing: "processing",
    completed: "completed",
    failed: "failed",
    cancelled: "cancelled"
  }

  validates :idempotency_key, presence: true, uniqueness: true
  validates :payload_digest, presence: true

  before_validation :set_payload_digest

  def inflight?
    !completed? && !cancelled?
  end

  private

  def set_payload_digest
    return if payload_digest.present?

    self.payload_digest = AsyncRequests::Utils::PayloadDigest.call(payload || {})
  end
end

