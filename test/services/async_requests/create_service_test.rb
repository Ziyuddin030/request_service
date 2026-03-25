require "test_helper"

class CreateServiceTest < ActiveSupport::TestCase
  test "concurrent create does not duplicate records" do
    Sidekiq::Worker.clear_all
    AsyncRequest.delete_all

    idempotency_key = "idem-concurrent-1"
    payload = { "foo" => "bar" }

    mutex = Mutex.new
    cv = ConditionVariable.new
    ready = 0
    thread_count = 2

    results = Queue.new

    threads = thread_count.times.map do
      Thread.new do
        AsyncRequest.connection_pool.with_connection do
          mutex.synchronize do
            ready += 1
            cv.signal if ready == thread_count
            cv.wait(mutex) while ready < thread_count
          end

          begin
            result = AsyncRequests::CreateService.new.call(idempotency_key:, payload:)
            results << [ :ok, result.dig(:data, :id) ]
          end
        end
      end
    end

    threads.each(&:join)

    records = AsyncRequest.where(idempotency_key:)
    assert_equal 1, records.count

    # Both threads should succeed and return the same record id.
    returned_ids = []
    while results.size.positive?
      returned_ids << results.pop.last
    end
    assert_equal thread_count, returned_ids.size
    assert_equal 1, returned_ids.uniq.size

    # We might enqueue multiple times due to concurrency/dedup retries,
    # but only one worker should process the request.
    assert_operator AsyncRequests::ProcessJob.jobs.size, :>=, 1
  end

  test "same payload with different idempotency keys deduplicates while not completed/cancelled" do
    Sidekiq::Worker.clear_all
    AsyncRequest.delete_all

    payload = { "foo" => "bar" }

    results = Queue.new
    threads = 2.times.map do |i|
      Thread.new do
        result = AsyncRequests::CreateService.new.call(
          idempotency_key: "idem-payload-dedupe-#{i}",
          payload: payload
        )
        results << result.dig(:data, :id)
      end
    end

    threads.each(&:join)

    ids = []
    while results.size.positive?
      ids << results.pop
    end

    assert_equal 1, ids.uniq.size
    assert_equal 1, AsyncRequest.where(payload: payload).count
    assert_operator AsyncRequests::ProcessJob.jobs.size, :>=, 1
  end

  test "same payload with different idempotency keys creates new row when existing request is failed" do
    Sidekiq::Worker.clear_all
    AsyncRequest.delete_all

    payload = { "foo" => "bar" }

    failed = AsyncRequest.create!(
      idempotency_key: "idem-failed-seed-1",
      status: :failed,
      payload: payload,
      response: { "error" => "Downstream failure" },
      processed_at: Time.current
    )

    res1 = AsyncRequests::CreateService.new.call(
      idempotency_key: "idem-failed-seed-2",
      payload: payload
    )
    res2 = AsyncRequests::CreateService.new.call(
      idempotency_key: "idem-failed-seed-3",
      payload: payload
    )

    assert_not_equal failed.id, res1.dig(:data, :id)
    assert_not_equal failed.id, res2.dig(:data, :id)
    assert_equal 2, AsyncRequest.where(payload: payload).count
  end
end
