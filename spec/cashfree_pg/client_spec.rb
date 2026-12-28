# frozen_string_literal: true

require "pp"

RSpec.describe CashfreePg::Client do
  it "hides the secret in inspect, to_s, pp, and as_json" do
    client = build_client

    expect(client.inspect).to include("client_secret=[FILTERED]")
    expect(client.inspect).not_to include(ClientHelper::SECRET)
    expect(client.to_s).not_to include(ClientHelper::SECRET)
    expect(PP.pp(client, +"")).not_to include(ClientHelper::SECRET)
    expect(client.as_json).to include("client_secret" => "[FILTERED]")
    expect(client.as_json.to_s).not_to include(ClientHelper::SECRET)
  end

  it "strips and freezes credentials so external mutation cannot break redaction" do
    raw_secret = "  #{ClientHelper::SECRET}\n"
    client = build_client(client_secret: raw_secret)
    raw_secret.replace("mutated")

    expect(client.client_secret).to eq(ClientHelper::SECRET)
    expect(client.client_secret).to be_frozen
  end

  it "uses the sandbox and production hosts" do
    expect(build_client.base_url).to eq("https://sandbox.cashfree.com/pg")
    expect(build_client(environment: :production).base_url).to eq("https://api.cashfree.com/pg")
  end

  it "rejects a custom base URL unless it is an explicit https test URL" do
    expect { build_client(base_url: "https://example.test") }
      .to raise_error(ArgumentError, /allow_custom_base_url/)
    expect { build_client(base_url: "http://example.test", allow_custom_base_url: true) }
      .to raise_error(ArgumentError, /https/)
    expect(build_client(base_url: "https://example.test/", allow_custom_base_url: true).base_url)
      .to eq("https://example.test")
  end

  it "rejects a blank secret and an unknown environment" do
    expect { build_client(client_secret: "  ") }.to raise_error(ArgumentError, /client_secret/)
    expect { build_client(client_id: "  ") }.to raise_error(ArgumentError, /client_id/)
    expect { build_client(api_version: "") }.to raise_error(ArgumentError, /api_version/)
    expect { build_client(environment: :live) }.to raise_error(ArgumentError, /environment/)
    expect { build_client(environment: :live, base_url: "https://example.test", allow_custom_base_url: true) }
      .to raise_error(ArgumentError, /environment/)
  end

  it "rejects invalid custom base URLs and timeouts" do
    ["https://", 123, "https://user:pass@example.test/pg",
     "https://example.test/pg?a=1", "https://example.test/pg#frag"].each do |bad_url|
      expect { build_client(base_url: bad_url, allow_custom_base_url: true) }
        .to raise_error(ArgumentError, /https/)
    end
    expect { build_client(open_timeout: 0) }.to raise_error(ArgumentError, /open_timeout/)
    expect { build_client(open_timeout: Complex(1, 0)) }.to raise_error(ArgumentError, /open_timeout/)
    expect { build_client(read_timeout: -5) }.to raise_error(ArgumentError, /read_timeout/)
    expect { build_client(read_timeout: "10") }.to raise_error(ArgumentError, /read_timeout/)
  end

  it "eagerly initializes resources so a frozen client works" do
    client = build_client.freeze

    expect(client.orders).to be_a(CashfreePg::Orders)
    expect(client.payments).to be_a(CashfreePg::Payments)
    expect(client.refunds).to be_a(CashfreePg::Refunds)
    expect(client.payment_links).to be_a(CashfreePg::PaymentLinks)
    expect(client.settlements).to be_a(CashfreePg::Settlements)
  end

  it "configures open and read timeouts on the connection" do
    connection = build_client(open_timeout: 5, read_timeout: 15).instance_variable_get(:@connection)

    expect(connection.options.open_timeout).to eq(5)
    expect(connection.options.timeout).to eq(15)
  end

  it "accepts a custom Faraday adapter" do
    stubs = Faraday::Adapter::Test::Stubs.new do |stub|
      stub.get("/pg/orders/order_1") { [200, { "Content-Type" => "application/json" }, '{"order_id":"order_1"}'] }
    end
    custom_client = build_client(adapter: [:test, stubs])

    expect(custom_client.orders.fetch("order_1").order_id).to eq("order_1")
    stubs.verify_stubbed_calls
  end

  it "keeps a separate connection on each client" do
    first = build_client
    second = build_client(client_id: "cf_other", client_secret: "other-secret-value")

    expect(first.instance_variable_get(:@connection)).not_to equal(second.instance_variable_get(:@connection))
    expect(described_class.class_variables).to be_empty
  end

  it "verifies TLS and does not follow redirects or log" do
    connection = build_client.instance_variable_get(:@connection)
    names = connection.builder.handlers.map(&:name)

    expect(connection.ssl.verify).to be(true)
    expect(names.grep(/Logger|FollowRedirects/)).to be_empty
  end
end
