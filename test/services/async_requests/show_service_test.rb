require "test_helper"

class ShowServiceTest < ActiveSupport::TestCase
  test "returns presentation hash for existing record" do
    AsyncRequest.delete_all
    record = AsyncRequest.create!(
      idempotency_key: "idem-show-1",
      status: :completed,
      payload: { "a" => 1 },
      response: { "processed" => true },
      processed_at: Time.current
    )

    data = AsyncRequests::ShowService.new.call(async_request_id: record.id)

    assert_equal record.id, data[:id]
    assert_equal "idem-show-1", data[:idempotency_key]
    assert_equal "completed", data[:status]
    assert_equal({ "a" => 1 }, data[:payload])
    assert_equal({ "processed" => true }, data[:response])
    assert_equal false, data[:may_sidekiq_retry]
    assert data[:created_at].present?
  end

  test "truncates huge response in presentation" do
    AsyncRequest.delete_all
    huge = { "x" => "y" * 20_000 }
    record = AsyncRequest.create!(
      idempotency_key: "idem-show-big",
      status: :failed,
      payload: { "n" => "1" },
      response: huge
    )

    data = AsyncRequests::ShowService.new.call(async_request_id: record.id)

    assert data[:response].is_a?(Hash)
    assert_equal true, data[:response][:truncated]
    assert_operator data[:response][:byte_size], :>, AsyncRequests::ShowService::MAX_RESPONSE_JSON_BYTES
  end

  test "may_sidekiq_retry true for retryable failed" do
    AsyncRequest.delete_all
    record = AsyncRequest.create!(
      idempotency_key: "idem-show-retry",
      status: :failed,
      payload: { "n" => "1" },
      response: { "error" => "oops" }
    )

    data = AsyncRequests::ShowService.new.call(async_request_id: record.id)

    assert_equal true, data[:may_sidekiq_retry]
  end

  test "may_sidekiq_retry false when permanent" do
    AsyncRequest.delete_all
    record = AsyncRequest.create!(
      idempotency_key: "idem-show-perm",
      status: :failed,
      payload: { "n" => "1" },
      response: { "error" => "x", "permanent" => true }
    )

    data = AsyncRequests::ShowService.new.call(async_request_id: record.id)

    assert_equal false, data[:may_sidekiq_retry]
  end

  test "raises NotFoundError when missing" do
    AsyncRequest.delete_all

    assert_raises AsyncRequests::Errors::NotFoundError do
      AsyncRequests::ShowService.new.call(async_request_id: 42)
    end
  end
end
