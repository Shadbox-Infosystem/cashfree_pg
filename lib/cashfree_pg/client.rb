# frozen_string_literal: true

require "faraday"
require "uri"
require_relative "request"

module CashfreePg
  # One merchant's credentials and the calls made with them.
  #
  # Checkout, refunds and payment links are available on this client.
  #
  # @example
  #   client = CashfreePg::Client.new(
  #     client_id: ENV.fetch("CASHFREE_CLIENT_ID"),
  #     client_secret: ENV.fetch("CASHFREE_CLIENT_SECRET"),
  #     environment: :sandbox
  #   )
  class Client
    # Cashfree sandbox Payment Gateway base URL.
    SANDBOX_URL = "https://sandbox.cashfree.com/pg"

    # Cashfree production Payment Gateway base URL.
    PRODUCTION_URL = "https://api.cashfree.com/pg"

    # Default Cashfree API version sent in `x-api-version`.
    DEFAULT_API_VERSION = "2025-01-01"

    # @return [String]
    attr_reader :client_id

    # @api private
    # @return [String]
    attr_reader :client_secret

    # @return [Symbol]
    attr_reader :environment

    # @return [String]
    attr_reader :api_version

    # @return [String]
    attr_reader :base_url

    # @!attribute [r] orders
    #   @return [Orders]
    #   @example
    #     client.orders.create(order_amount: "10.10", order_currency: "INR")
    # @!attribute [r] payments
    #   @return [Payments]
    #   @example
    #     client.payments.upi(order, channel: :intent)
    # @!attribute [r] refunds
    #   @return [Refunds]
    #   @example
    #     client.refunds.create("order_123", refund_amount: "10.10", refund_id: "refund_00912")
    # @!attribute [r] payment_links
    #   @return [PaymentLinks]
    #   @example
    #     client.payment_links.fetch("link_123")
    # @!attribute [r] settlements
    #   @return [Settlements]
    #   @example
    #     client.settlements.for_order("order_123")
    attr_reader :refunds, :payment_links, :orders, :payments, :settlements

    # @param client_id [String]
    # @param client_secret [String]
    # @param environment [Symbol] `:sandbox` or `:production`
    # @param api_version [String]
    # @param open_timeout [Numeric]
    # @param read_timeout [Numeric]
    # @param base_url [String, nil] test-only override; must be https
    # @param allow_custom_base_url [Boolean]
    # @param adapter [Symbol, Array, nil] Faraday adapter (e.g. `:net_http_persistent`)
    def initialize(client_id:, client_secret:, environment: :sandbox, api_version: DEFAULT_API_VERSION,
                   open_timeout: 30, read_timeout: 60, base_url: nil, allow_custom_base_url: false,
                   adapter: Faraday.default_adapter)
      @client_id = required_string(client_id, "client_id")
      @client_secret = required_string(client_secret, "client_secret")
      @environment = environment
      @api_version = required_string(api_version, "api_version")
      @base_url = resolve_base_url(base_url, allow_custom_base_url)
      @public_headers = build_public_headers.freeze
      @auth_headers = @public_headers.merge("x-client-id" => @client_id, "x-client-secret" => @client_secret).freeze
      @connection = build_connection(positive_timeout(open_timeout, "open_timeout"),
                                     positive_timeout(read_timeout, "read_timeout"),
                                     adapter || Faraday.default_adapter)
      init_resources
    end

    # @param path [String] absolute path on the Cashfree host, such as `/orders`
    # @param params [Hash, nil] query parameters
    # @param skip_auth [Boolean] omit client id and secret; `x-api-version` is still sent
    # @return [Response]
    # @example
    #   client.get("/orders/order_123")
    def get(path, params: nil, skip_auth: false)
      call(:get, path, params: params, skip_auth: skip_auth)
    end

    # @param path [String]
    # @param body [Hash, nil]
    # @param skip_auth [Boolean]
    # @param idempotency_key [String, nil] sent as `x-idempotency-key`; the gem does not retry
    # @return [Response]
    # @example
    #   client.post("/orders", { order_amount: "10.10", order_currency: "INR" })
    def post(path, body = nil, skip_auth: false, idempotency_key: nil)
      call(:post, path, body: body, skip_auth: skip_auth, idempotency_key: idempotency_key)
    end

    # @param path [String]
    # @param body [Hash]
    # @param skip_auth [Boolean]
    # @param idempotency_key [String, nil]
    # @return [Response]
    # @example
    #   client.patch("/orders/order_123", { order_status: "TERMINATED" })
    def patch(path, body, skip_auth: false, idempotency_key: nil)
      call(:patch, path, body: body, skip_auth: skip_auth, idempotency_key: idempotency_key)
    end

    # @param path [String]
    # @param body [Hash, nil]
    # @param skip_auth [Boolean]
    # @param idempotency_key [String, nil]
    # @return [Response]
    def put(path, body = nil, skip_auth: false, idempotency_key: nil)
      call(:put, path, body: body, skip_auth: skip_auth, idempotency_key: idempotency_key)
    end

    # @param path [String]
    # @param params [Hash, nil]
    # @param skip_auth [Boolean]
    # @param idempotency_key [String, nil]
    # @return [Response]
    def delete(path, params: nil, skip_auth: false, idempotency_key: nil)
      call(:delete, path, params: params, skip_auth: skip_auth, idempotency_key: idempotency_key)
    end

    # @api private
    # @return [Hash{String => String}]
    def default_headers(skip_auth: false)
      skip_auth ? @public_headers : @auth_headers
    end

    # Keeps the secret redacted during ActiveSupport/JSON serialization.
    #
    # @return [Hash{String => Object}]
    def as_json(*)
      {
        "environment" => environment.to_s,
        "api_version" => api_version,
        "client_id" => client_id,
        "client_secret" => "[FILTERED]"
      }
    end

    # `pp` uses this too, so the secret stays hidden there as well.
    #
    # @return [String] client secret is always `[FILTERED]`
    def inspect
      "#<CashfreePg::Client environment=#{environment.inspect} api_version=#{api_version.inspect} " \
        "client_id=#{client_id.inspect} client_secret=[FILTERED]>"
    end
    alias to_s inspect

    private

    def init_resources
      @orders = Orders.new(self)
      @payments = Payments.new(self)
      @refunds = Refunds.new(self)
      @payment_links = PaymentLinks.new(self)
      @settlements = Settlements.new(self)
    end

    def call(method, path, **)
      Request.new(self, @connection).perform(method, path, **)
    end

    def required_string(value, name)
      string = value.to_s.strip
      raise ArgumentError, "#{name} is required" if string.empty?

      string.freeze
    end

    def resolve_base_url(custom, allowed)
      env_url = environment_url
      return env_url if custom.nil?
      raise ArgumentError, "base_url is only allowed when allow_custom_base_url: true" unless allowed
      raise ArgumentError, "base_url must use https" unless valid_https_url?(custom)

      custom.chomp("/")
    end

    def valid_https_url?(value)
      return false unless value.is_a?(String)

      uri = URI.parse(value)
      uri.is_a?(URI::HTTPS) && !uri.host.to_s.empty? &&
        uri.userinfo.nil? && uri.query.nil? && uri.fragment.nil?
    rescue URI::InvalidURIError
      false
    end

    def positive_timeout(value, name)
      return value if value.is_a?(Numeric) && !value.is_a?(Complex) && value.finite? && value.positive?

      raise ArgumentError, "#{name} must be a positive number"
    end

    def build_public_headers
      {
        "User-Agent" => "cashfree_pg/#{VERSION} ruby/#{RUBY_VERSION}",
        "Accept" => "application/json",
        "Content-Type" => "application/json",
        "x-api-version" => @api_version
      }
    end

    def environment_url
      case environment
      when :sandbox then SANDBOX_URL
      when :production then PRODUCTION_URL
      else
        raise ArgumentError, "environment must be :sandbox or :production"
      end
    end

    def build_connection(open_timeout, read_timeout, adapter)
      Faraday.new(url: base_url) do |faraday|
        faraday.options.open_timeout = open_timeout
        faraday.options.timeout = read_timeout
        faraday.ssl.verify = true
        faraday.adapter(*Array(adapter))
      end
    end
  end
end
