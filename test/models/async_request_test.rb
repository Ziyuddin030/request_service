require "test_helper"

class AsyncRequestTest < ActiveSupport::TestCase
  test "inflight is pending or processing only" do
    AsyncRequest.delete_all

    assert_predicate AsyncRequest.create!(
      idempotency_key: "idem-inflight-pending",
      status: :pending,
      payload: { "n" => "pending" }
    ), :inflight?

    assert_predicate AsyncRequest.create!(
      idempotency_key: "idem-inflight-processing",
      status: :processing,
      payload: { "n" => "processing" },
      processing_started_at: Time.current
    ), :inflight?

    refute_predicate AsyncRequest.create!(
      idempotency_key: "idem-inflight-completed",
      status: :completed,
      payload: { "n" => "completed" },
      response: {},
      processed_at: Time.current
    ), :inflight?

    refute_predicate AsyncRequest.create!(
      idempotency_key: "idem-inflight-failed",
      status: :failed,
      payload: { "n" => "failed" },
      response: { "error" => "x" }
    ), :inflight?

    refute_predicate AsyncRequest.create!(
      idempotency_key: "idem-inflight-cancelled",
      status: :cancelled,
      payload: { "n" => "cancelled" }
    ), :inflight?
  end

  test "rejects payload over serialized size cap" do
    AsyncRequest.delete_all

    huge = { "x" => "a" * 600_000 }
    record = AsyncRequest.new(
      idempotency_key: "idem-payload-too-big",
      status: :pending,
      payload: huge
    )

    refute_predicate record, :valid?
    assert record.errors[:payload].any? { |m| m.include?("maximum") }
  end
end
