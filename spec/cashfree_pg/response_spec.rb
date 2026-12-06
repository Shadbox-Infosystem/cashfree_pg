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

  it "exposes array data via to_h without raising on hash accessors" do
    array_response = described_class.new([{ "refund_id" => "ref_1" }], status: 200, request_id: "req_3")

    expect(array_response.to_h).to eq([{ "refund_id" => "ref_1" }])
    expect(array_response["refund_id"]).to be_nil
    expect(array_response.dig("order", "refund_id")).to be_nil
    expect(array_response).not_to respond_to(:refund_id)
  end
end
