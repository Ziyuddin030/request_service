class AsyncRequest < ApplicationRecord
  enum :status, {
    pending: "pending",
    processing: "processing",
    completed: "completed",
    failed: "failed",
    cancelled: "cancelled"
  }

  validates :idempotency_key, presence: true, uniqueness: true
end

