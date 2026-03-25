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
    assert_match(/idempotency/i, body["message"].join(" "))
  end
end

