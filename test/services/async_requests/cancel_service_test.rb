require "test_helper"

class CancelServiceTest < ActiveSupport::TestCase
  test "cancels pending request" do
    AsyncRequest.delete_all
    record = AsyncRequest.create!(
      idempotency_key: "idem-cancel-svc-pending",
      status: :pending,
      payload: { "n" => "1" }
    )

    out = AsyncRequests::CancelService.new.call(async_request_id: record.id)

    assert_equal record.id, out.id
    assert_predicate out, :cancelled?
    assert_nil out.processing_lease_jid
  end

  test "cancels processing request and clears lease" do
    AsyncRequest.delete_all
    record = AsyncRequest.create!(
      idempotency_key: "idem-cancel-svc-proc",
      status: :processing,
      payload: { "n" => "2" },
      processing_started_at: Time.current,
      processing_lease_jid: "jid-123"
    )

    out = AsyncRequests::CancelService.new.call(async_request_id: record.id)

    assert_predicate out, :cancelled?
    assert_nil out.processing_lease_jid
  end

  test "does not change completed request" do
    AsyncRequest.delete_all
    record = AsyncRequest.create!(
      idempotency_key: "idem-cancel-svc-done",
      status: :completed,
      payload: { "n" => "3" },
      response: { "ok" => true },
      processed_at: Time.current
    )

    out = AsyncRequests::CancelService.new.call(async_request_id: record.id)

    assert_predicate out, :completed?
  end

  test "does not change failed request" do
    AsyncRequest.delete_all
    record = AsyncRequest.create!(
      idempotency_key: "idem-cancel-svc-fail",
      status: :failed,
      payload: { "n" => "4" },
      response: { "error" => "x" }
    )

    out = AsyncRequests::CancelService.new.call(async_request_id: record.id)

    assert_predicate out, :failed?
  end

  test "raises NotFoundError for missing id" do
    AsyncRequest.delete_all

    error = assert_raises AsyncRequests::Errors::NotFoundError do
      AsyncRequests::CancelService.new.call(async_request_id: 999_999)
    end

    assert_match(/not found/i, error.message)
  end
end
