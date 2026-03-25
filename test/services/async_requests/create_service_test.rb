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
            results << [:ok, result.dig(:data, :id)]
          rescue AsyncRequests::Errors::DuplicateIdempotencyKeyError => e
            results << [:dup, e.message]
          end
        end
      end
    end

    threads.each(&:join)

    records = AsyncRequest.where(idempotency_key:)
    assert_equal 1, records.count

    ok_count = 0
    while results.size.positive?
      ok_count += 1 if results.pop.first == :ok
    end

    assert_equal 1, ok_count

    assert_equal 1, AsyncRequests::ProcessJob.jobs.size
  end
end

