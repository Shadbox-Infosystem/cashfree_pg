# frozen_string_literal: true

module CashfreePg
  # Payments for an order, including UPI via Cashfree order sessions.
  #
  # The gem talks only to Cashfree. It never connects to NPCI or a bank.
  # Calling Order Pay from a server needs Cashfree's S2S feature enabled.
  # A 403 is a {PermissionError} that says so.
  class Payments < Resource
    # Cashfree channel names. `:intent` is UPI intent; Cashfree calls that channel `link`.
    CHANNELS = {
      intent: "link",
      link: "link",
      qr: "qrcode",
      qrcode: "qrcode",
      pod_qr: "podQrCode",
      collect: "collect"
    }.freeze

    # @param order_id [String]
    # @return [Array<Response>]
    # @example
    #   client.payments.list("order_123")
    def list(order_id)
      list_of(@client.get("#{order_path(order_id)}/payments"), "payments")
    end

    # @param order_id [String]
    # @param cf_payment_id [String]
    # @return [Response]
    # @example
    #   client.payments.fetch("order_123", "12376123")
    def fetch(order_id, cf_payment_id)
      @client.get("#{order_path(order_id)}/payments/#{segment(cf_payment_id, "cf_payment_id")}")
    end

    # Start a UPI payment on an order session. No client secret is sent.
    #
    # Channels: `:intent` (opens the UPI app), `:qr` (QR image), `:collect` (legacy; needs `upi_id`).
    # Sandbox collect VPAs include `testsuccess@gocash`.
    #
    # @param order [Response, Hash, String] order response, or the payment_session_id
    # @param channel [Symbol, String]
    # @param upi_id [String, nil] required for `:collect`
    # @param options [Hash] other Cashfree UPI fields, such as `upi_expiry_minutes`
    # @return [Response]
    # @example
    #   client.payments.upi(order, channel: :intent)
    #   client.payments.upi(order, channel: :collect, upi_id: "testsuccess@gocash")
    def upi(order, channel:, upi_id: nil, **options)
      cashfree_channel = resolve_channel(channel)
      raise ArgumentError, "collect requires upi_id" if cashfree_channel == "collect" && upi_id.nil?

      check_vpa!(upi_id) if upi_id
      upi = strip_keys(options, %w[channel upi_id]).merge({ channel: cashfree_channel, upi_id: upi_id }.compact)
      pay(order, payment_method: { upi: upi })
    end

    # Start a payment on an order session for any Cashfree payment method (`card`, `netbanking`,
    # `wallet`, `app`, `upi`, `emi`, `paylater`). No client secret is sent.
    #
    # @param order [Response, Hash, String] order response, or the payment_session_id
    # @param payment_method [Hash] Cashfree `payment_method` payload
    # @param options [Hash] top-level Order Pay fields, such as `transaction_expiry_time` or `offer_id`
    # @return [Response]
    # @example
    #   client.payments.pay(order, payment_method: { netbanking: { channel: "link", netbanking_bank_code: 3003 } })
    def pay(order, payment_method:, **options)
      unless payment_method.is_a?(Hash) && !payment_method.empty?
        raise ArgumentError, "payment_method must be a non-empty Hash"
      end

      payload = strip_keys(options, %w[payment_session_id payment_method])
                .merge(payment_session_id: session_id(order), payment_method: payment_method)
      post_order_session(payload)
    end

    # Submit or resend a Native OTP challenge for a pending payment.
    #
    # @param cf_payment_id [String]
    # @param action [Symbol, String] `:submit_otp` or `:resend_otp`
    # @param otp [String, Integer, nil] required when action is `:submit_otp`
    # @return [Response]
    # @example
    #   client.payments.authenticate("3991872901", action: :submit_otp, otp: "111000")
    def authenticate(cf_payment_id, action:, otp: nil)
      name = action.to_s.upcase
      otp_value = otp&.to_s&.strip
      validate_otp!(name, otp, otp_value)

      body = { action: name, otp: otp_value }.compact
      @client.post("/orders/pay/authenticate/#{segment(cf_payment_id, "cf_payment_id")}", body)
    end

    # Capture or void a pre-authorised payment. `CAPTURE` requires an amount.
    #
    # @param order_id [String]
    # @param action [Symbol, String] `:capture` or `:void`
    # @param amount [String, Integer, BigDecimal, nil]
    # @param idempotency_key [String, nil]
    # @return [Response]
    # @example
    #   client.payments.authorize("order_123", action: :capture, amount: "10.10", idempotency_key: "cap_1")
    def authorize(order_id, action:, amount: nil, idempotency_key: nil)
      name = action.to_s.upcase
      raise ArgumentError, "action must be CAPTURE or VOID" unless %w[CAPTURE VOID].include?(name)
      raise ArgumentError, "CAPTURE requires an amount" if name == "CAPTURE" && amount.nil?
      raise ArgumentError, "VOID does not take an amount" if name == "VOID" && !amount.nil?

      body = { action: name, amount: amount }.compact
      @client.post("#{order_path(order_id)}/authorization", body, idempotency_key: idempotency_key)
    end

    private

    def post_order_session(payload)
      @client.post("/orders/sessions", payload, skip_auth: true)
    rescue PermissionError => e
      raise PermissionError.new(
        "#{e.message}. Order Pay from a server needs Cashfree S2S enabled on the account",
        status: e.status, code: e.code, type: e.type,
        request_id: e.request_id, raw_body: e.raw_body
      )
    end

    def resolve_channel(channel)
      key = channel.to_sym if channel.respond_to?(:to_sym)
      cashfree_channel = CHANNELS[key]
      return cashfree_channel if cashfree_channel

      raise ArgumentError, "channel must be one of #{CHANNELS.keys.join(", ")}"
    end

    def session_id(order)
      if order.is_a?(String)
        raise ArgumentError, "payment_session_id is required" if order.strip.empty?

        return order
      end

      id = order["payment_session_id"] || order[:payment_session_id] if order.respond_to?(:[])
      raise ArgumentError, "payment_session_id is required" if id.nil? || id.to_s.strip.empty?

      id
    end

    def validate_otp!(name, otp, otp_value)
      raise ArgumentError, "action must be SUBMIT_OTP or RESEND_OTP" unless %w[SUBMIT_OTP RESEND_OTP].include?(name)
      raise ArgumentError, "SUBMIT_OTP requires otp" if name == "SUBMIT_OTP" && otp_value.to_s.empty?
      raise ArgumentError, "RESEND_OTP does not take otp" if name == "RESEND_OTP" && !otp.nil?
    end

    def strip_keys(hash, reserved)
      hash.reject { |key, _| reserved.include?(key.to_s) }
    end

    def check_vpa!(upi_id)
      return if upi_id.to_s.match?(/\A[^@\s]+@[^@\s]+\z/)

      raise ArgumentError, "upi_id must look like name@bank"
    end
  end
end
