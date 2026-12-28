# frozen_string_literal: true

RSpec.describe CashfreePg::Payments do
  let(:client) { build_client }
  let(:order) { CashfreePg::Response.new(JSON.parse(fixture("order")), status: 200, request_id: "req") }
  let(:sessions_url) { sandbox_url("/orders/sessions") }

  def upi_sent
    sent = nil
    expect(a_request(:post, sessions_url).with { |req| sent = JSON.parse(req.body) }).to have_been_made
    sent
  end

  it "lists and fetches payments for an order" do
    stub_request(:get, sandbox_url("/orders/order_123/payments")).to_return(status: 200, body: fixture("payments"))
    stub_request(:get, sandbox_url("/orders/order_123/payments/12376123"))
      .to_return(status: 200, body: JSON.parse(fixture("payments")).first.to_json)

    listed = client.payments.list("order_123")

    expect(listed.map(&:payment_status)).to eq(["SUCCESS"])
    expect(listed.first["payment_amount"]).to eq(BigDecimal("10.10"))
    expect(client.payments.fetch("order_123", "12376123").cf_payment_id).to eq("12376123")
  end

  it "raises APIError when the payments list is not an array" do
    stub_request(:get, sandbox_url("/orders/order_123/payments")).to_return(status: 200, body: "{}")

    expect { client.payments.list("order_123") }.to raise_error(CashfreePg::APIError, /not an array/)
  end

  it "starts a UPI intent on the session without the client secret" do
    stub_request(:post, sessions_url).to_return(status: 200, body: fixture("upi_intent"))

    expect(client.payments.upi(order, channel: :intent).channel).to eq("link")
    expect(a_request(:post, sessions_url).with do |req|
      headers = headers_of(req)
      !headers.key?("x-client-secret") && headers["x-api-version"] == "2025-01-01"
    end).to have_been_made
    expect(upi_sent).to eq(
      "payment_session_id" => "session_test_abc", "payment_method" => { "upi" => { "channel" => "link" } }
    )
  end

  it "maps QR to Cashfree's channel name and accepts a session id string" do
    stub_request(:post, sessions_url).to_return(status: 200, body: "{}")

    client.payments.upi("session_test_abc", channel: :qr)

    expect(upi_sent.dig("payment_method", "upi", "channel")).to eq("qrcode")
  end

  it "maps pod_qr and accepts string channel names" do
    stub_request(:post, sessions_url).to_return(status: 200, body: "{}")

    client.payments.upi("session_test_abc", channel: "pod_qr")

    expect(upi_sent.dig("payment_method", "upi", "channel")).to eq("podQrCode")
  end

  it "sends a collect VPA, drops reserved string/symbol option keys, and passes other UPI options" do
    stub_request(:post, sessions_url).to_return(status: 200, body: "{}")

    client.payments.upi(
      order,
      channel: :collect,
      upi_id: "testsuccess@gocash",
      upi_expiry_minutes: 10,
      "channel" => "evil",
      "upi_id" => "evil@bank"
    )

    expect(upi_sent.dig("payment_method", "upi"))
      .to eq("channel" => "collect", "upi_id" => "testsuccess@gocash", "upi_expiry_minutes" => 10)
  end

  it "rejects a bad channel, a missing or malformed VPA, and a missing session" do
    expect { client.payments.upi(order, channel: :nope) }.to raise_error(ArgumentError, /channel/)
    expect { client.payments.upi(order, channel: nil) }.to raise_error(ArgumentError, /channel/)
    expect { client.payments.upi(order, channel: :collect) }.to raise_error(ArgumentError, /upi_id/)
    expect { client.payments.upi(order, channel: :collect, upi_id: "not a vpa") }
      .to raise_error(ArgumentError, /name@bank/)
    expect { client.payments.upi({}, channel: :intent) }.to raise_error(ArgumentError, /payment_session_id/)
    expect { client.payments.upi("  ", channel: :intent) }.to raise_error(ArgumentError, /payment_session_id/)
  end

  it "starts a generic Order Pay call without the client secret and validates payment_method" do
    stub_request(:post, sessions_url).to_return(status: 200, body: { cf_payment_id: "3991872901" }.to_json)

    response = client.payments.pay(
      order,
      payment_method: { netbanking: { channel: "link", netbanking_bank_code: 3003 } },
      transaction_expiry_time: "2026-12-31T10:20:12+05:30",
      "payment_session_id" => "evil_session",
      "payment_method" => { "card" => {} }
    )

    expect(response.cf_payment_id).to eq("3991872901")
    expect(a_request(:post, sessions_url).with do |req|
      headers = headers_of(req)
      body = JSON.parse(req.body)
      !headers.key?("x-client-secret") &&
        body["payment_session_id"] == "session_test_abc" &&
        body["transaction_expiry_time"] == "2026-12-31T10:20:12+05:30" &&
        body["payment_method"].keys == ["netbanking"] &&
        body.dig("payment_method", "netbanking", "netbanking_bank_code") == 3003
    end).to have_been_made.once

    expect { client.payments.pay(order, payment_method: {}) }.to raise_error(ArgumentError, /payment_method/)
    expect { client.payments.pay(order, payment_method: "upi") }.to raise_error(ArgumentError, /payment_method/)
  end

  it "submits and resends OTP for Native OTP authentication and validates inputs" do
    url = sandbox_url("/orders/pay/authenticate/3991872901")
    stub_request(:post, url).to_return(
      status: 200,
      body: { action: "SUBMIT_OTP", authenticate_status: "SUCCESS" }.to_json
    )

    res = client.payments.authenticate("3991872901", action: :submit_otp, otp: " 111000 ")
    expect(res.authenticate_status).to eq("SUCCESS")

    client.payments.authenticate("3991872901", action: :resend_otp)

    expect(a_request(:post, url).with { |req| req.body == '{"action":"SUBMIT_OTP","otp":"111000"}' })
      .to have_been_made.once
    expect(a_request(:post, url).with { |req| req.body == '{"action":"RESEND_OTP"}' })
      .to have_been_made.once

    expect { client.payments.authenticate("3991872901", action: :check) }
      .to raise_error(ArgumentError, /SUBMIT_OTP or RESEND_OTP/)
    expect { client.payments.authenticate("3991872901", action: :submit_otp, otp: " ") }
      .to raise_error(ArgumentError, /otp/)
    expect { client.payments.authenticate("3991872901", action: :resend_otp, otp: "111000") }
      .to raise_error(ArgumentError, /RESEND_OTP/)
    expect { client.payments.authenticate("399/bad", action: :resend_otp) }
      .to raise_error(ArgumentError, /cf_payment_id/)
  end

  it "explains S2S when Order Pay returns 403" do
    stub_request(:post, sessions_url).to_return(
      status: 403,
      body: { type: "permission_error", code: "forbidden", message: "not allowed" }.to_json
    )

    expect { client.payments.upi(order, channel: :intent) }
      .to raise_error(CashfreePg::PermissionError, /S2S/) { |e| expect(e.code).to eq("forbidden") }
  end

  it "captures a pre-authorised payment with an idempotency key" do
    url = sandbox_url("/orders/order_123/authorization")
    stub_request(:post, url).to_return(status: 200, body: "{}")

    client.payments.authorize("order_123", action: :capture, amount: "10.10", idempotency_key: "cap_1")

    expect(a_request(:post, url).with do |req|
      req.body == '{"action":"CAPTURE","amount":10.10}' && headers_of(req)["x-idempotency-key"] == "cap_1"
    end).to have_been_made.once
  end

  it "voids a pre-authorised payment without an amount" do
    url = sandbox_url("/orders/order_123/authorization")
    stub_request(:post, url).to_return(status: 200, body: "{}")

    client.payments.authorize("order_123", action: :void, idempotency_key: "void_1")

    expect(a_request(:post, url).with do |req|
      req.body == '{"action":"VOID"}' && headers_of(req)["x-idempotency-key"] == "void_1"
    end).to have_been_made.once
  end

  it "validates the authorization action and amount" do
    expect { client.payments.authorize("order_123", action: :refund) }.to raise_error(ArgumentError, /CAPTURE or VOID/)
    expect { client.payments.authorize("order_123", action: :capture) }.to raise_error(ArgumentError, /amount/)
    expect { client.payments.authorize("order_123", action: :void, amount: "1.00") }
      .to raise_error(ArgumentError, /VOID/)
  end
end
