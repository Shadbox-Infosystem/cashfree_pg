# frozen_string_literal: true

RSpec.describe CashfreePg::Request do
  let(:client) { build_client }

  describe "headers and money" do
    it "sends auth, version, request id, and a plain JSON amount" do
      stub_request(:post, sandbox_url("/orders")).to_return(
        status: 200,
        body: { order_id: "order_123", order_amount: 10.10 }.to_json,
        headers: { "Content-Type" => "application/json", "x-request-id" => "cf_req" }
      )

      response = client.post("/orders", { order_amount: BigDecimal("10.10"), order_currency: "INR" })

      expect(a_request(:post, sandbox_url("/orders")).with do |req|
        headers = headers_of(req)
        body = req.body
        headers["x-client-id"] == "cf_test_id" &&
          headers["x-client-secret"] == ClientHelper::SECRET &&
          headers["x-api-version"] == "2025-01-01" &&
          headers["x-request-id"].to_s != "" &&
          headers["user-agent"].start_with?("cashfree_pg/") &&
          body.include?('"order_amount":10.10') &&
          !body.include?("e2")
      end).to have_been_made.once

      expect(response.order_id).to eq("order_123")
      expect(response["order_amount"]).to eq(BigDecimal("10.10"))
      expect(response.request_id).to eq("cf_req")
      expect(response.status).to eq(200)
    end

    it "skips only the secret headers" do
      stub_request(:post, sandbox_url("/orders/sessions")).to_return(status: 200, body: "{}")

      client.post("/orders/sessions", { payment_method: { upi: {} } }, skip_auth: true)

      expect(a_request(:post, sandbox_url("/orders/sessions")).with do |req|
        headers = headers_of(req)
        !headers.key?("x-client-id") &&
          !headers.key?("x-client-secret") &&
          headers["x-api-version"] == "2025-01-01"
      end).to have_been_made
    end

    it "sends an idempotency key and does not retry a failed POST" do
      stub_request(:post, sandbox_url("/links")).to_return(status: 500, body: { message: "down" }.to_json)

      expect { client.post("/links", { link_amount: "1.00" }, idempotency_key: "key_1") }
        .to raise_error(CashfreePg::APIError)

      expect(a_request(:post, sandbox_url("/links")).with do |req|
        headers_of(req)["x-idempotency-key"] == "key_1"
      end).to have_been_made.once
    end

    it "sends query params on GET and supports PUT, PATCH options, and DELETE" do
      stub_request(:get, sandbox_url("/orders/x?status=PAID")).to_return(status: 200, body: "{}")
      stub_request(:patch, sandbox_url("/orders/x")).to_return(status: 200, body: "{}")
      stub_request(:put, sandbox_url("/orders/x")).to_return(status: 200, body: "{}")
      stub_request(:delete, sandbox_url("/orders/x?force=true")).to_return(status: 200, body: "{}")

      client.get("/orders/x", params: { status: "PAID", ignored: nil })
      client.patch("/orders/x", { order_status: "TERMINATED" }, skip_auth: true, idempotency_key: "pat_1")
      client.put("/orders/x", { order_amount: "12.00" }, idempotency_key: "put_1")
      client.delete("/orders/x", params: { force: "true" }, idempotency_key: "del_1")

      expect(a_request(:get, sandbox_url("/orders/x?status=PAID"))).to have_been_made.once
      expect(a_request(:patch, sandbox_url("/orders/x")).with do |req|
        !headers_of(req).key?("x-client-secret") && headers_of(req)["x-idempotency-key"] == "pat_1"
      end).to have_been_made.once
      expect(a_request(:put, sandbox_url("/orders/x")).with do |req|
        req.body == '{"order_amount":12.00}' && headers_of(req)["x-idempotency-key"] == "put_1"
      end).to have_been_made.once
      expect(a_request(:delete, sandbox_url("/orders/x?force=true")).with do |req|
        headers_of(req)["x-idempotency-key"] == "del_1"
      end).to have_been_made.once
    end
  end

  describe "errors" do
    {
      400 => CashfreePg::InvalidRequestError,
      401 => CashfreePg::AuthenticationError,
      403 => CashfreePg::PermissionError,
      404 => CashfreePg::NotFoundError,
      409 => CashfreePg::ConflictError,
      422 => CashfreePg::ValidationError,
      429 => CashfreePg::RateLimitError,
      500 => CashfreePg::APIError,
      302 => CashfreePg::APIError
    }.each do |status, error_class|
      it "maps HTTP #{status} to #{error_class.name}" do
        stub_request(:get, sandbox_url("/orders/x")).to_return(
          status: status,
          body: { type: "api_error", code: "bad", message: "nope", client_secret: ClientHelper::SECRET }.to_json,
          headers: { "Location" => "http://evil.test/steal" }
        )
        stub_request(:get, "http://evil.test/steal")

        expect { client.get("/orders/x") }.to raise_error(error_class) { |error|
          expect(error.status).to eq(status)
          expect(error.code).to eq("bad")
          expect(error.message).to include("status=#{status}", "request_id=")
          expect(error.message).not_to include(ClientHelper::SECRET)
          expect(error.inspect).not_to include(ClientHelper::SECRET)
          expect(error.raw_body).to include(ClientHelper::SECRET)
        }

        expect(a_request(:get, "http://evil.test/steal")).not_to have_been_made
      end
    end

    it "filters a secret that Cashfree echoes in the error message, code, or type" do
      stub_request(:get, sandbox_url("/orders/x")).to_return(
        status: 400,
        body: {
          code: "bad_#{ClientHelper::SECRET}",
          type: "type_#{ClientHelper::SECRET}",
          message: "leaked #{ClientHelper::SECRET}"
        }.to_json
      )

      expect { client.get("/orders/x") }.to raise_error(CashfreePg::InvalidRequestError) { |error|
        expect(error.message).to include("[FILTERED]")
        expect(error.message).not_to include(ClientHelper::SECRET)
        expect(error.code).to eq("bad_[FILTERED]")
        expect(error.type).to eq("type_[FILTERED]")
        expect(error.inspect).not_to include(ClientHelper::SECRET)
      }
    end

    it "parses an empty 200 body as an empty hash" do
      stub_request(:get, sandbox_url("/orders/x")).to_return(status: 200, body: "")

      expect(client.get("/orders/x").to_h).to eq({})
    end

    it "handles a non-JSON 5xx error body" do
      stub_request(:get, sandbox_url("/orders/x")).to_return(status: 502, body: "<html>Bad Gateway</html>")

      expect { client.get("/orders/x") }.to raise_error(CashfreePg::APIError, /status=502/)
    end

    it "raises TimeoutError on GET without asking callers to fetch before retrying" do
      stub_request(:get, sandbox_url("/orders/x")).to_raise(Net::ReadTimeout.new("read timeout"))

      expect { client.get("/orders/x") }.to raise_error(CashfreePg::TimeoutError) { |error|
        expect(error.message).not_to include("fetch before retrying")
      }
    end

    it "maps Errno::ETIMEDOUT to TimeoutError" do
      stub_request(:get, sandbox_url("/orders/x")).to_raise(Errno::ETIMEDOUT)

      expect { client.get("/orders/x") }.to raise_error(CashfreePg::TimeoutError)
    end

    it "raises TimeoutError once when a POST times out after the request is sent" do
      stub_request(:post, sandbox_url("/orders")).to_raise(Net::ReadTimeout.new("read timeout"))

      expect { client.post("/orders", { order_amount: "10.00" }) }
        .to raise_error(CashfreePg::TimeoutError, /fetch before retrying/)

      expect(a_request(:post, sandbox_url("/orders"))).to have_been_made.once
    end

    it "raises APIError for a success response that is not JSON" do
      stub_request(:get, sandbox_url("/orders/x")).to_return(status: 200, body: "<html>")

      expect { client.get("/orders/x") }.to raise_error(CashfreePg::APIError, /invalid JSON/)
    end

    it "warns that timed-out PATCH, PUT, and DELETE calls have an unknown outcome" do
      stub_request(:patch, sandbox_url("/orders/x")).to_raise(Net::ReadTimeout.new("read timeout"))
      stub_request(:put, sandbox_url("/orders/x")).to_raise(Net::ReadTimeout.new("read timeout"))
      stub_request(:delete, sandbox_url("/orders/x")).to_raise(Net::ReadTimeout.new("read timeout"))

      expect { client.patch("/orders/x", { order_status: "TERMINATED" }) }
        .to raise_error(CashfreePg::TimeoutError, /fetch before retrying/)
      expect { client.put("/orders/x", { order_status: "ACTIVE" }) }
        .to raise_error(CashfreePg::TimeoutError, /fetch before retrying/)
      expect { client.delete("/orders/x") }
        .to raise_error(CashfreePg::TimeoutError, /fetch before retrying/)
    end

    it "raises ConnectionError when the host cannot be reached or TLS fails" do
      [Errno::ECONNREFUSED, Errno::ECONNRESET, SocketError, Faraday::SSLError.new("tls")].each do |err|
        stub_request(:get, sandbox_url("/orders/x")).to_raise(err)

        expect { client.get("/orders/x") }.to raise_error(CashfreePg::ConnectionError)
      end
    end
  end

  it "rejects non-relative, protocol-relative, control-char, and traversal paths, and bad inputs" do
    [nil, 123, "orders", "https://evil.test/orders", "//evil.test/orders",
     "/orders/../links", "/orders/%2e%2e/links", "/orders/.%2e/links", "/orders/%2e./links",
     "/orders/%252e%252e/links", "/orders/a%2f..%2flinks", "/orders/a\\..\\links",
     "/orders/..#fragment", "/orders/x\r\nEvil: 1"].each do |bad_path|
      expect { client.get(bad_path) }.to raise_error(ArgumentError, /relative path/)
    end
    expect { client.get("/orders/x", params: "status=PAID") }.to raise_error(ArgumentError, /params/)
    expect { client.post("/orders", "raw-string") }.to raise_error(ArgumentError, /body must be a Hash/)
    expect { client.post("/orders", {}, idempotency_key: "  ") }
      .to raise_error(ArgumentError, /idempotency_key/)
    expect { client.post("/orders", {}, idempotency_key: 123) }
      .to raise_error(ArgumentError, /idempotency_key/)
  end
end
