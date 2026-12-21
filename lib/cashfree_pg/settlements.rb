# frozen_string_literal: true

module CashfreePg
  # Settlement details and reconciliation for a merchant account.
  class Settlements < Resource
    # @param order_id [String] merchant order id
    # @return [Response]
    # @example
    #   client.settlements.for_order("order_123")
    def for_order(order_id)
      @client.get("#{order_path(order_id)}/settlements")
    end

    # @param pagination [Hash] cursor pagination options (`limit`, `cursor`)
    # @param filters [Hash, nil] optional filters (`cf_settlement_ids`, `settlement_utrs`, `settlement_status`, dates)
    # @return [Response]
    # @example
    #   client.settlements.list(pagination: { limit: 10 }, filters: { settlement_status: ["SUCCESS"] })
    def list(pagination:, filters: nil)
      @client.post("/settlements", query_body(pagination, filters))
    end

    # @param pagination [Hash] cursor pagination options (`limit`, `cursor`)
    # @param filters [Hash, nil] optional reconciliation filters
    # @return [Response]
    # @example
    #   client.settlements.recon(pagination: { limit: 10 }, filters: { start_date: "2025-01-01T00:00:00Z" })
    def recon(pagination:, filters: nil)
      @client.post("/settlement/recon", query_body(pagination, filters))
    end

    private

    def query_body(pagination, filters)
      raise ArgumentError, "pagination must be a non-empty Hash" unless pagination.is_a?(Hash) && !pagination.empty?
      raise ArgumentError, "filters must be a Hash" if filters && !filters.is_a?(Hash)

      { pagination: pagination, filters: filters }.compact
    end
  end
end
