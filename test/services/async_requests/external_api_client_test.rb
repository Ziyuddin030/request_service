require "test_helper"
require "socket"

class ExternalApiClientTest < ActiveSupport::TestCase
  test "stub mode returns processed payload" do
    client = AsyncRequests::Processors::ExternalApiClient.new(downstream_url: "")
    out = client.submit(idempotency_key: "k", payload: { "a" => 1 })

    assert_equal true, out[:processed]
    assert_equal({ "a" => 1 }, out[:payload])
  end

  test "connection failure is retryable DownstreamFailure" do
    client = AsyncRequests::Processors::ExternalApiClient.new(
      downstream_url: "http://127.0.0.1:9/",
      open_timeout_s: 0.2,
      read_timeout_s: 0.2
    )

    assert_raises AsyncRequests::Processors::ExternalApiClient::DownstreamFailure do
      client.submit(idempotency_key: "k", payload: { "a" => 1 })
    end
  end

  test "downstream HTTP 422 maps to NonRetryableProcessingError" do
    body = '{"error":"invalid"}'
    with_one_shot_http_server("422 Unprocessable Entity", body) do |port|
      client = AsyncRequests::Processors::ExternalApiClient.new(
        downstream_url: "http://127.0.0.1:#{port}/",
        open_timeout_s: 2,
        read_timeout_s: 2
      )

      error = assert_raises AsyncRequests::Errors::NonRetryableProcessingError do
        client.submit(idempotency_key: "k", payload: { "x" => 1 })
      end
      assert_match(/422/, error.message)
    end
  end

  test "downstream HTTP 503 maps to DownstreamFailure" do
    with_one_shot_http_server("503 Service Unavailable", "unavailable") do |port|
      client = AsyncRequests::Processors::ExternalApiClient.new(
        downstream_url: "http://127.0.0.1:#{port}/api",
        open_timeout_s: 2,
        read_timeout_s: 2
      )

      assert_raises AsyncRequests::Processors::ExternalApiClient::DownstreamFailure do
        client.submit(idempotency_key: "k", payload: { "x" => 1 })
      end
    end
  end

  private

  def with_one_shot_http_server(status_line, body)
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    thread = Thread.new do
      sock = server.accept
      while (line = sock.gets) && line != "\r\n" && line != "\n"
        # drain request
      end
      sock.print [
        "HTTP/1.1 #{status_line}\r\n",
        "Content-Type: application/json\r\n",
        "Content-Length: #{body.bytesize}\r\n",
        "Connection: close\r\n",
        "\r\n",
        body
      ].join
      sock.close
    ensure
      server.close
    end

    sleep 0.05
    yield port
    thread.join(5)
  end
end
