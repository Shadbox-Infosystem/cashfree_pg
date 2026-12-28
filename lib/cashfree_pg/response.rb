# frozen_string_literal: true

module CashfreePg
  # Hash-like Cashfree response. Field names stay as Cashfree sends them.
  #
  # Use {#[]} or {#dig} for keys that collide with Ruby methods (`hash`, `class`, `method`).
  class Response
    # @return [Integer]
    attr_reader :status

    # @return [String]
    attr_reader :request_id

    # @param data [Hash, Array]
    # @param status [Integer]
    # @param request_id [String]
    def initialize(data, status:, request_id:)
      @data = data
      @status = status
      @request_id = request_id
    end

    # @param key [String, Symbol]
    # @return [Object, nil]
    def [](key)
      body[key.to_s]
    end

    # @param keys [Array<String, Symbol, Integer>]
    # @return [Object, nil]
    def dig(*keys)
      body.dig(*keys.map { |key| key.is_a?(Symbol) ? key.to_s : key })
    end

    # @return [Hash, Array]
    def to_h
      deep_dup(@data)
    end

    # Avoids dumping raw response values (such as customer PII) into logs.
    #
    # @return [String]
    def inspect
      shape = @data.is_a?(Array) ? "size=#{@data.size}" : "keys=#{body.keys.inspect}"
      "#<#{self.class.name} status=#{status.inspect} request_id=#{request_id.inspect} #{shape}>"
    end
    alias to_s inspect

    # @param name [Symbol]
    # @return [Object]
    def method_missing(name, *args)
      key = name.to_s
      if args.empty? && !name.end_with?("=") && body.key?(key) && !reserved_method?(name)
        body[key]
      else
        super
      end
    end

    # @param name [Symbol]
    # @param include_private [Boolean]
    # @return [Boolean]
    def respond_to_missing?(name, include_private = false)
      (body.key?(name.to_s) && !reserved_method?(name)) || super
    end

    private

    def reserved_method?(name)
      self.class.method_defined?(name) || self.class.private_method_defined?(name)
    end

    # @return [Hash]
    def body
      @data.is_a?(Hash) ? @data : {}
    end

    def deep_dup(value)
      case value
      when Hash then value.transform_values { |item| deep_dup(item) }
      when Array then value.map { |item| deep_dup(item) }
      else value
      end
    end
  end
end
