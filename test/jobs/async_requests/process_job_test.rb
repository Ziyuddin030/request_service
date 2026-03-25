require "test_helper"

class ProcessJobTest < ActiveSupport::TestCase
  test "skips cancelled requests" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-skip-cancelled-1",
      status: :cancelled,
      payload: { "foo" => "bar" },
      response: nil,
      processed_at: nil
    )

    assert_nothing_raised do
      AsyncRequests::ProcessJob.new.perform(record.id)
    end

    record.reload
    assert_equal "cancelled", record.status
    assert_nil record.response
    assert_nil record.processed_at
  end

  test "processes pending requests to completed" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-process-1",
      status: :pending,
      payload: { "foo" => "bar" }
    )

    assert_nothing_raised do
      AsyncRequests::ProcessJob.new.perform(record.id)
    end

    record.reload
    assert_equal "completed", record.status
    assert_not_nil record.processed_at
    assert_equal true, record.response["processed"]
    assert_equal({ "foo" => "bar" }, record.response["payload"])
  end

  test "avoids duplicate processing when status is already processing" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-processing-1",
      status: :processing,
      payload: { "should_fail" => true }
    )

    assert_nothing_raised do
      AsyncRequests::ProcessJob.new.perform(record.id)
    end

    record.reload
    assert_equal "processing", record.status
    assert_nil record.response
    assert_nil record.processed_at
  end

  test "marks failed and re-raises on downstream failure (enables retries)" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-fail-1",
      status: :pending,
      payload: { "should_fail" => true }
    )

    assert_raises RuntimeError do
      AsyncRequests::ProcessJob.new.perform(record.id)
    end

    record.reload
    assert_equal "failed", record.status
    assert_not_nil record.response
    assert_match(/Downstream failure/i, record.response["error"])
  end

  test "skips completed requests" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-skip-completed-1",
      status: :completed,
      payload: { "should_fail" => true },
      response: { "processed" => true },
      processed_at: Time.current
    )

    assert_nothing_raised do
      AsyncRequests::ProcessJob.new.perform(record.id)
    end

    record.reload
    assert_equal "completed", record.status
    assert_equal({ "processed" => true }, record.response)
  end
end

