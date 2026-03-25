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

    assert_raises AsyncRequests::Processors::ExternalApiClient::DownstreamFailure do
      AsyncRequests::ProcessJob.new.perform(record.id)
    end

    record.reload
    assert_equal "failed", record.status
    assert_not_nil record.response
    assert_match(/Downstream failure/i, record.response["error"])
  end

  test "does not mark completed if cancelled while downstream work is running" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-cancel-during-run-1",
      status: :pending,
      payload: { "foo" => "bar" }
    )

    started = Queue.new
    allow_finish = Queue.new
    calls_mutex = Mutex.new
    calls = { submit: 0 }

    external_client = Class.new do
      define_method(:initialize) do |started_queue:, allow_queue:, calls:, calls_mutex:|
        @started_queue = started_queue
        @allow_queue = allow_queue
        @calls = calls
        @calls_mutex = calls_mutex
      end

      def submit(idempotency_key:, payload:)
        @calls_mutex.synchronize do
          @calls[:submit] += 1
        end

        @started_queue << true
        @allow_queue.pop

        { processed: true, payload: payload }
      end
    end

    client = external_client.new(
      started_queue: started,
      allow_queue: allow_finish,
      calls: calls,
      calls_mutex: calls_mutex
    )

    processor = AsyncRequests::Processors::RequestProcessor.new(external_client: client)
    job = AsyncRequests::ProcessJob.new(request_processor: processor)

    t = Thread.new { job.perform(record.id) }

    # Ensure the job has entered downstream processing.
    started.pop

    # Cancel while the downstream work is blocked.
    AsyncRequests::CancelService.new.call(async_request_id: record.id)

    # Let downstream work finish and the job attempt to update completion.
    allow_finish << true

    t.join

    record.reload
    assert_equal "cancelled", record.status
    assert_nil record.response
    assert_nil record.processed_at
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

  test "concurrent jobs only call downstream once" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-concurrent-job-1",
      status: :pending,
      payload: { "foo" => "bar" }
    )

    started = Queue.new
    allow_submit = Queue.new
    calls = { count: 0 }
    calls_mutex = Mutex.new

    external_client = Class.new do
      define_method(:initialize) do |started_queue:, allow_queue:, calls_counter:, counter_mutex:|
        @started_queue = started_queue
        @allow_queue = allow_queue
        @calls_counter = calls_counter
        @counter_mutex = counter_mutex
      end

      def submit(idempotency_key:, payload:)
        @counter_mutex.synchronize do
          @calls_counter[:count] += 1
        end

        @started_queue << true
        @allow_queue.pop

        { processed: true, payload: payload }
      end
    end

    client = external_client.new(
      started_queue: started,
      allow_queue: allow_submit,
      calls_counter: calls,
      counter_mutex: calls_mutex
    )

    processor = AsyncRequests::Processors::RequestProcessor.new(external_client: client)
    job1 = AsyncRequests::ProcessJob.new(request_processor: processor)
    job2 = AsyncRequests::ProcessJob.new(request_processor: processor)

    t1 = Thread.new { job1.perform(record.id) }

    # Wait until job1 has set `processing` and started the downstream submit.
    started.pop

    t2 = Thread.new { job2.perform(record.id) }
    t2.join

    # Let job1 finish.
    allow_submit << true
    t1.join

    record.reload
    assert_equal "completed", record.status
    assert_equal 1, calls[:count]
  end
end

