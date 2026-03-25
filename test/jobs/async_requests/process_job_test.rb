require "test_helper"
require "sidekiq/job_retry"

class ProcessJobTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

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
    assert_equal "stub", record.response["mode"]
  end

  test "avoids duplicate processing when status is already processing" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-processing-1",
      status: :processing,
      payload: { "should_fail" => true },
      processing_started_at: Time.current
    )

    assert_nothing_raised do
      AsyncRequests::ProcessJob.new.perform(record.id)
    end

    record.reload
    assert_equal "processing", record.status
    assert_nil record.response
    assert_nil record.processed_at
  end

  test "reclaims stale processing after worker loss and completes" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-stale-processing-1",
      status: :pending,
      payload: { "foo" => "bar" }
    )
    record.update_columns(
      status: "processing",
      processing_started_at: 45.minutes.ago,
      updated_at: 45.minutes.ago
    )

    assert_nothing_raised do
      AsyncRequests::ProcessJob.new.perform(record.id)
    end

    record.reload
    assert_equal "completed", record.status
    assert_not_nil record.processed_at
  end

  test "marks failed and re-raises on downstream failure (enables retries)" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-fail-1",
      status: :pending,
      payload: { "should_fail" => true }
    )

    assert_raises AsyncRequests::Processors::ExternalApiClient::DownstreamFailure do
      AsyncRequests::ProcessJob.new.perform(record.id)
    end

    record.reload
    assert_equal "failed", record.status
    assert_not_nil record.response
    assert_match(/Downstream failure/i, record.response["error"])
    assert_nil record.response["permanent"]
    assert_equal 1, record.failure_attempt_count
    assert_equal "AsyncRequests::Processors::ExternalApiClient::DownstreamFailure", record.last_error_class
    assert_not_nil record.last_error_at
  end

  test "marks failed and skips Sidekiq retry on non-retryable downstream error" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-fail-permanent-1",
      status: :pending,
      payload: { "permanent_failure" => true }
    )

    assert_raises Sidekiq::JobRetry::Skip do
      AsyncRequests::ProcessJob.new.perform(record.id)
    end

    record.reload
    assert_equal "failed", record.status
    assert_equal true, record.response["permanent"]
    assert_match(/permanent downstream rejection/i, record.response["error"])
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

  test "does not complete when cancelled during downstream work" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-cancel-mid-1",
      status: :pending,
      payload: { "foo" => "bar" }
    )

    processor = Class.new do
      define_method(:process) do |async_request|
        AsyncRequests::CancelService.new.call(async_request_id: async_request.id)
        { ok: true, response: { would_have: "completed" } }
      end
    end.new

    assert_nothing_raised do
      AsyncRequests::ProcessJob.new(request_processor: processor).perform(record.id)
    end

    record.reload
    assert_equal "cancelled", record.status
    assert_nil record.processed_at
  end

  test "sidekiq_retries_exhausted callback records timestamp on row" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-exhausted-1",
      status: :failed,
      payload: { "n" => "1" },
      response: { "error" => "x" }
    )

    block = AsyncRequests::ProcessJob.sidekiq_retries_exhausted_block
    assert block
    block.call({ "args" => [ record.id ] }, StandardError.new("final"))

    record.reload
    assert_not_nil record.retries_exhausted_at
  end

  test "same Sidekiq jid can resume fresh processing lease after crash" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-same-jid-1",
      status: :pending,
      payload: { "foo" => "bar" }
    )
    record.update_columns(
      status: "processing",
      processing_started_at: Time.current,
      processing_lease_jid: "same-jid-resume"
    )

    job = AsyncRequests::ProcessJob.new
    job.define_singleton_method(:jid) { "same-jid-resume" }

    assert_nothing_raised do
      job.perform(record.id)
    end

    record.reload
    assert_equal "completed", record.status
    assert_not_nil record.processed_at
  end
end
