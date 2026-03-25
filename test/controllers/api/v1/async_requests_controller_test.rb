require "test_helper"
require "json"

class AsyncRequestsControllerTest < ActionDispatch::IntegrationTest
  API_HEADERS = {
    "ACCEPT" => "application/json",
    "Origin" => "http://localhost:5173"
  }.freeze

  test "create returns 202 and persists async request" do
    AsyncRequest.delete_all

    assert_difference -> { AsyncRequest.count }, 1 do
      post "/api/v1/async_requests",
        params: {
          async_request: {
            idempotency_key: "idem-202-1",
            payload: { "foo" => "bar" }
          }
        },
        headers: API_HEADERS,
        as: :json

      assert_response :accepted

      body = JSON.parse(response.body)
      assert body["id"].present?
      assert_equal "pending", body["status"]

      record = AsyncRequest.find(body["id"])
      assert_equal "idem-202-1", record.idempotency_key
      assert_equal({ "foo" => "bar" }, record.payload)
      assert_equal "pending", record.status
    end
  end

  test "show returns 200 with safe presentation" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-show-api-1",
      status: :completed,
      payload: { "x" => 1 },
      response: { "ok" => true },
      processed_at: Time.current
    )

    get "/api/v1/async_requests/#{record.id}",
      headers: API_HEADERS

    assert_response :ok
    body = JSON.parse(response.body)
    assert_equal record.id, body["id"]
    assert_equal "idem-show-api-1", body["idempotency_key"]
    assert_equal "completed", body["status"]
    assert_equal false, body["may_sidekiq_retry"]
    assert body["created_at"].present?
    assert_not body.key?("payload_digest")
  end

  test "show returns 404 when missing" do
    AsyncRequest.delete_all

    get "/api/v1/async_requests/999999",
      headers: API_HEADERS

    assert_response :not_found
    body = JSON.parse(response.body)
    assert_equal "not_found", body["error"]
  end

  test "duplicate idempotency_key returns 409 with proper error message" do
    AsyncRequest.delete_all

    post "/api/v1/async_requests",
      params: {
        async_request: {
          idempotency_key: "idem-dup-1",
          payload: { "foo" => "bar" }
        }
      },
      headers: API_HEADERS,
      as: :json

    assert_response :accepted

    post "/api/v1/async_requests",
      params: {
        async_request: {
          idempotency_key: "idem-dup-1",
          payload: { "foo" => "baz" }
        }
      },
      headers: API_HEADERS,
      as: :json

    assert_response :conflict

    body = JSON.parse(response.body)
    assert_equal "duplicate_idempotency_key", body["error"]
    assert_match(/already exists/i, body["message"])
  end

  test "same payload with different idempotency keys returns existing inflight request (202)" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-payload-dup-1",
      status: :pending,
      payload: { "foo" => "bar" }
    )

    post "/api/v1/async_requests",
      params: {
        async_request: {
          idempotency_key: "idem-payload-dup-2",
          payload: { "foo" => "bar" }
        }
      },
      headers: API_HEADERS,
      as: :json

    assert_response :accepted

    body = JSON.parse(response.body)
    assert_equal record.id, body["id"]
    assert_equal "pending", body["status"]

    assert_equal 1, AsyncRequest.where(idempotency_key: [ "idem-payload-dup-1", "idem-payload-dup-2" ]).count
  end

  test "same payload with different idempotency keys creates new row if completed/cancelled" do
    AsyncRequest.delete_all

    completed = AsyncRequest.create!(
      idempotency_key: "idem-payload-terminal-1",
      status: :completed,
      payload: { "foo" => "bar" },
      response: { "processed" => true },
      processed_at: Time.current
    )

    assert_difference -> { AsyncRequest.count }, 1 do
      post "/api/v1/async_requests",
        params: {
          async_request: {
            idempotency_key: "idem-payload-terminal-2",
            payload: { "foo" => "bar" }
          }
        },
        headers: API_HEADERS,
        as: :json

      assert_response :accepted

      body = JSON.parse(response.body)
      assert_equal "pending", body["status"]
      assert_not_equal completed.id, body["id"]
    end
  end

  test "same payload with different idempotency keys creates new row when existing request is failed" do
    Sidekiq::Worker.clear_all
    AsyncRequest.delete_all

    failed = AsyncRequest.create!(
      idempotency_key: "idem-failed-1",
      status: :failed,
      payload: { "foo" => "bar" },
      response: { "error" => "Downstream failure" },
      processed_at: Time.current
    )

    post "/api/v1/async_requests",
      params: {
        async_request: {
          idempotency_key: "idem-failed-2",
          payload: { "foo" => "bar" }
        }
      },
      headers: API_HEADERS,
      as: :json

    assert_response :accepted

    body = JSON.parse(response.body)
    assert_not_equal failed.id, body["id"]
    assert_equal "pending", body["status"]

    assert_equal 2, AsyncRequest.where(idempotency_key: [ "idem-failed-1", "idem-failed-2" ]).count
    assert_equal 1, AsyncRequests::ProcessJob.jobs.size
  end

  test "duplicate idempotency_key with same payload returns 202 for completed" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-replay-completed-1",
      status: :completed,
      payload: { "foo" => "bar" },
      response: { processed: true },
      processed_at: Time.current
    )

    post "/api/v1/async_requests",
      params: {
        async_request: {
          idempotency_key: "idem-replay-completed-1",
          payload: { "foo" => "bar" }
        }
      },
      headers: API_HEADERS,
      as: :json

    assert_response :accepted

    body = JSON.parse(response.body)
    assert_equal record.id, body["id"]
    assert_equal "completed", body["status"]
  end

  test "duplicate idempotency_key with same payload returns 202 for cancelled" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-replay-cancelled-1",
      status: :cancelled,
      payload: { "foo" => "bar" },
      response: nil,
      processed_at: nil
    )

    post "/api/v1/async_requests",
      params: {
        async_request: {
          idempotency_key: "idem-replay-cancelled-1",
          payload: { "foo" => "bar" }
        }
      },
      headers: API_HEADERS,
      as: :json

    assert_response :accepted

    body = JSON.parse(response.body)
    assert_equal record.id, body["id"]
    assert_equal "cancelled", body["status"]
  end

  test "cancel returns 202 and updates status to cancelled" do
    record = AsyncRequest.create!(
      idempotency_key: "idem-cancel-1",
      status: :pending,
      payload: {}
    )

    post "/api/v1/async_requests/#{record.id}/cancel",
      params: {},
      headers: API_HEADERS,
      as: :json

    assert_response :accepted

    body = JSON.parse(response.body)
    assert_equal record.id, body["id"]
    assert_equal "cancelled", body["status"]

    assert_equal "cancelled", AsyncRequest.find(record.id).status
  end

  test "cancel does not overwrite completed requests" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-cancel-completed-1",
      status: :completed,
      payload: { "foo" => "bar" },
      response: { "processed" => true },
      processed_at: Time.current
    )

    post "/api/v1/async_requests/#{record.id}/cancel",
      params: {},
      headers: API_HEADERS,
      as: :json

    assert_response :accepted

    body = JSON.parse(response.body)
    assert_equal record.id, body["id"]
    assert_equal "completed", body["status"]
    assert_equal "completed", AsyncRequest.find(record.id).status
  end

  test "cancel does not overwrite failed requests" do
    AsyncRequest.delete_all

    record = AsyncRequest.create!(
      idempotency_key: "idem-cancel-failed-1",
      status: :failed,
      payload: { "foo" => "bar" },
      response: { "error" => "Downstream failure" }
    )

    post "/api/v1/async_requests/#{record.id}/cancel",
      params: {},
      headers: API_HEADERS,
      as: :json

    assert_response :accepted

    body = JSON.parse(response.body)
    assert_equal record.id, body["id"]
    assert_equal "failed", body["status"]
    assert_equal "failed", AsyncRequest.find(record.id).status
  end

  test "cancel returns 404 when record does not exist" do
    AsyncRequest.delete_all

    post "/api/v1/async_requests/999999/cancel",
      params: {},
      headers: API_HEADERS,
      as: :json

    assert_response :not_found

    body = JSON.parse(response.body)
    assert_equal "not_found", body["error"]
    assert_match(/not found/i, body["message"])
  end

  test "missing async_request returns 400" do
    AsyncRequest.delete_all

    post "/api/v1/async_requests",
      params: {},
      headers: API_HEADERS,
      as: :json

    assert_response :bad_request

    body = JSON.parse(response.body)
    assert_equal "bad_request", body["error"]
  end

  test "missing idempotency_key returns 400 bad_request" do
    AsyncRequest.delete_all

    post "/api/v1/async_requests",
      params: {
        async_request: {
          payload: { "foo" => "bar" }
        }
      },
      headers: API_HEADERS,
      as: :json

    assert_response :bad_request

    body = JSON.parse(response.body)
    assert_equal "bad_request", body["error"]
    assert_match(/idempotency/i, body["message"].to_s)
    assert body["details"].is_a?(Array)
  end

  test "show returns 400 for non-numeric id" do
    AsyncRequest.delete_all

    get "/api/v1/async_requests/not-a-number",
      headers: API_HEADERS

    assert_response :bad_request
    body = JSON.parse(response.body)
    assert_equal "bad_request", body["error"]
  end
end
