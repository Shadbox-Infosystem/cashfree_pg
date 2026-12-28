# frozen_string_literal: true

RSpec.describe CashfreePg::Response do
  subject(:response) do
    described_class.new(
      { "order_id" => "order_123", "hash" => "not-the-ruby-hash", "customer_details" => { "customer_id" => "cust_1" } },
      status: 200,
      request_id: "req_1"
    )
  end

  it "reads fields without hiding Ruby methods" do
    expect(response.order_id).to eq("order_123")
    expect(response["hash"]).to eq("not-the-ruby-hash")
    expect(response.hash).to be_a(Integer)
    expect(response.dig(:customer_details, :customer_id)).to eq("cust_1")
    expect(response.status).to eq(200)
    expect(response.request_id).to eq("req_1")
    expect(response.to_h).to include("order_id" => "order_123")
  end

  it "does not invent readers for missing keys or private Kernel methods" do
    with_private = described_class.new({ "format" => "json", "body" => "raw" }, status: 200, request_id: "req_2")

    expect(response).not_to respond_to(:missing)
    expect { response.missing }.to raise_error(NoMethodError)
    expect(with_private).not_to respond_to(:format)
    expect(with_private).not_to respond_to(:body)
    expect(with_private["format"]).to eq("json")
  end

  it "supports integer array indices in dig and deep-dups to_h" do
    nested = described_class.new(
      { "data" => [{ "settlement_amount" => BigDecimal("9.80") }] },
      status: 200,
      request_id: "req_4"
    )

    expect(nested.dig(:data, 0, :settlement_amount)).to eq(BigDecimal("9.80"))
    copy = nested.to_h
    copy["data"].first["settlement_amount"] = BigDecimal("0")
    expect(nested.dig(:data, 0, :settlement_amount)).to eq(BigDecimal("9.80"))
  end

  it "redacts raw field values in inspect and to_s" do
    pii = described_class.new({ "customer_phone" => "9999999999" }, status: 200, request_id: "req_5")

    expect(pii.inspect).to include("status=200", 'request_id="req_5"', 'keys=["customer_phone"]')
    expect(pii.inspect).not_to include("9999999999")
    expect(pii.to_s).not_to include("9999999999")
  end

  it "exposes array data via a duped to_h without raising on hash accessors" do
    array_response = described_class.new([{ "refund_id" => "ref_1" }], status: 200, request_id: "req_3")
    duped = array_response.to_h
    duped.first["refund_id"] = "tampered"

    expect(array_response.to_h).to eq([{ "refund_id" => "ref_1" }])
    expect(array_response.inspect).to include("size=1")
    expect(array_response["refund_id"]).to be_nil
    expect(array_response.dig("order", "refund_id")).to be_nil
    expect(array_response).not_to respond_to(:refund_id)
  end
end
