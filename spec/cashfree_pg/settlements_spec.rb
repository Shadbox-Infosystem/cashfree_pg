# frozen_string_literal: true

RSpec.describe CashfreePg::Settlements do
  let(:client) { build_client }

  it "fetches settlements for an order" do
    stub_request(:get, sandbox_url("/orders/order_123/settlements"))
      .to_return(status: 200, body: fixture("order_settlement"))

    response = client.settlements.for_order("order_123")

    expect(response.dig(:settlement_details, :cf_settlement_id)).to eq("312048765")
    expect(response.dig(:payment_details, :settlement_amount)).to eq(BigDecimal("9.80"))
  end

  it "lists settlements with pagination and filters" do
    stub_request(:post, sandbox_url("/settlements")).to_return(status: 200, body: fixture("settlements_list"))

    response = client.settlements.list(
      pagination: { limit: 10 },
      filters: { settlement_status: ["SUCCESS"] }
    )

    expect(a_request(:post, sandbox_url("/settlements")).with do |req|
      JSON.parse(req.body) == {
        "pagination" => { "limit" => 10 },
        "filters" => { "settlement_status" => ["SUCCESS"] }
      }
    end).to have_been_made.once
    expect(response.cursor).to eq("cur_next_1")
    expect(response.data.first["settlement_amount"]).to eq(BigDecimal("9.80"))
  end

  it "fetches settlement reconciliation events" do
    stub_request(:post, sandbox_url("/settlement/recon")).to_return(status: 200, body: fixture("settlements_list"))

    response = client.settlements.recon(
      pagination: { limit: 10, cursor: "cur_1" },
      filters: { start_date: "2025-01-01T00:00:00Z" }
    )

    expect(a_request(:post, sandbox_url("/settlement/recon")).with do |req|
      JSON.parse(req.body) == {
        "pagination" => { "limit" => 10, "cursor" => "cur_1" },
        "filters" => { "start_date" => "2025-01-01T00:00:00Z" }
      }
    end).to have_been_made.once
    expect(response.data).to be_an(Array)
  end

  it "validates order_id, pagination, and filters" do
    expect { client.settlements.for_order(" ") }.to raise_error(ArgumentError, /order_id/)
    expect { client.settlements.list(pagination: {}) }.to raise_error(ArgumentError, /pagination/)
    expect { client.settlements.list(pagination: "10") }.to raise_error(ArgumentError, /pagination/)
    expect { client.settlements.recon(pagination: { limit: 10 }, filters: "bad") }
      .to raise_error(ArgumentError, /filters/)
  end
end
