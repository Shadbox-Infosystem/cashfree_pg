# frozen_string_literal: true

require "faraday"
require "json"
require "securerandom"
require "timeout"
require "uri"

module CashfreePg
  # Validates relative PG paths, blocking control characters and traversal variants.
  #
  # @api private
  module PathGuard
    module_function

    def valid?(path)
      path.is_a?(String) && path.start_with?("/") && !path.start_with?("//") &&
        !path.match?(/[\x00-\x1f\x7f]/) && !traversal?(path)
    end

    def traversal?(path)
      raw = path.split(/[?#]/, 2).first.to_s
      [raw, decode_twice(raw)].any? { |item| item.split(%r{[/\\]}).include?("..") }
    end

    def decode_twice(value)
      current = value
      2.times do
        decoded = URI.decode_uri_component(current)
        break if decoded == current

        current = decoded
      end
      current
    rescue ArgumentError
      value
    end
  end
  private_constant :PathGuard

  # One HTTPS call. No retries and no logging.
  #
  # @api private
  class Request
    # HTTP status codes mapped to typed {CashfreePg::Error} subclasses.
    STATUS_ERRORS = {
      400 => InvalidRequestError,
      401 => AuthenticationError,
      403 => PermissionError,
      404 => NotFoundError,
      409 => ConflictError,
      422 => ValidationError,
      429 => RateLimitError
    }.freeze

    # Exceptions mapped to {TimeoutError}.
    TIMEOUT_ERRORS = [Faraday::TimeoutError, Timeout::Error, Errno::ETIMEDOUT].freeze

    # Exceptions mapped to {ConnectionError}.
    CONNECTION_ERRORS = [
      Faraday::ConnectionFailed, Faraday::SSLError, Errno::ECONNREFUSED, Errno::ECONNRESET, EOFError, SocketError
    ].freeze

    # @param client [Client]
    # @param connection [Faraday::Connection]
    def initialize(client, connection)
      @client = client
      @connection = connection
    end

    # @param method [Symbol] `:get`, `:post`, `:patch`, `:put` or `:delete`
    # @param path [String]
    # @param body [Hash, nil]
    # @param params [Hash, nil]
    # @param skip_auth [Boolean]
    # @param idempotency_key [String, nil]
    # @return [Response]
    def perform(method, path, body: nil, params: nil, skip_auth: false, idempotency_key: nil)
      validate_inputs!(path, body, params, idempotency_key)
      @method = method
      @request_id = SecureRandom.uuid
      handle(dispatch(request_path(path), body, params, request_headers(skip_auth, idempotency_key)))
    rescue *TIMEOUT_ERRORS
      raise timeout_error
    rescue *CONNECTION_ERRORS
      raise ConnectionError.new("connection failed request_id=#{@request_id}", request_id: @request_id)
    end

    private

    def dispatch(path, body, params, headers)
      @connection.public_send(@method, path) do |req|
        req.headers.update(headers)
        apply_params(req, params)
        req.body = JSON.generate(Money.normalize(body)) if body
      end
    end

    def apply_params(req, params)
      return unless params

      compacted = params.compact
      req.params.update(compacted) unless compacted.empty?
    end

    def request_headers(skip_auth, idempotency_key)
      headers = @client.default_headers(skip_auth: skip_auth).merge("x-request-id" => @request_id)
      headers["x-idempotency-key"] = idempotency_key if idempotency_key
      headers
    end

    def handle(response)
      id = response.headers["x-request-id"]
      id = @request_id if id.nil? || id.empty?
      return success(response, id) if response.success?

      raise_api_error(response, id)
    end

    def success(response, request_id)
      data = parse_json(response.body)
      if data.nil?
        raise APIError.new("invalid JSON response status=#{response.status} request_id=#{request_id}",
                           status: response.status, request_id: request_id, raw_body: response.body.to_s)
      end

      Response.new(data, status: response.status, request_id: request_id)
    end

    def raise_api_error(response, request_id)
      payload = parse_json(response.body)
      payload = {} unless payload.is_a?(Hash)
      klass = STATUS_ERRORS.fetch(response.status, APIError)
      raise klass.new(
        error_message(response.status, payload, request_id),
        status: response.status,
        code: redact_or_nil(payload["code"]),
        type: redact_or_nil(payload["type"]),
        request_id: request_id,
        raw_body: response.body.to_s
      )
    end

    def error_message(status, payload, request_id)
      parts = ["status=#{status}"]
      parts << "code=#{redact(payload["code"])}" if payload["code"]
      parts << "type=#{redact(payload["type"])}" if payload["type"]
      detail = redact(payload["message"])
      parts << detail unless detail.empty?
      parts << "request_id=#{request_id}"
      parts.join(" ")
    end

    def redact(value)
      value.to_s.gsub(@client.client_secret, "[FILTERED]")
    end

    def redact_or_nil(value)
      value.nil? ? nil : redact(value)
    end

    # An empty body is `{}`. Invalid JSON is nil.
    def parse_json(raw)
      text = raw.to_s
      return {} if text.strip.empty?

      JSON.parse(text, decimal_class: BigDecimal)
    rescue JSON::ParserError
      nil
    end

    def timeout_error
      message = "request timed out request_id=#{@request_id}"
      message = "#{message}; outcome is unknown; fetch before retrying" unless @method == :get
      TimeoutError.new(message, request_id: @request_id)
    end

    # A leading slash would make Faraday drop the /pg prefix on the base URL.
    def request_path(path)
      path.delete_prefix("/")
    end

    def validate_inputs!(path, body, params, idempotency_key)
      validate_path!(path)
      raise ArgumentError, "body must be a Hash" if !body.nil? && !body.is_a?(Hash)
      raise ArgumentError, "params must be a Hash" if params && !params.is_a?(Hash)

      validate_idempotency_key!(idempotency_key)
    end

    def validate_idempotency_key!(key)
      return if key.nil?
      return if key.is_a?(String) && !key.strip.empty?

      raise ArgumentError, "idempotency_key must be a non-empty String"
    end

    def validate_path!(path)
      return if PathGuard.valid?(path)

      raise ArgumentError, "path must be a relative path starting with /"
    end
  end
end
