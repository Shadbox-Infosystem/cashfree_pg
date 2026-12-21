# Changelog

All notable changes to this project are documented in this file. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.2.0] - 2026-12-21

### Added

- `CashfreePg::Client`: `params:` support on `get`, `skip_auth:` / `idempotency_key:` on `patch`, `put` and `delete` raw HTTP helpers, optional `adapter:` keyword for persistent HTTP connections, and `client.settlements`.
- `CashfreePg::Payments#pay`: generic Order Pay on `POST /orders/sessions` for cards, netbanking, wallets, app, UPI, EMI, and paylater.
- `CashfreePg::Payments#authenticate`: submit or resend OTP on `POST /orders/pay/authenticate/{cf_payment_id}` for Native OTP flows.
- `CashfreePg::Settlements`: `for_order`, `list`, and `recon` endpoints for settlement tracking and reconciliation.

### Changed

- **Breaking:** `CashfreePg::Refunds#list` now returns `Array<CashfreePg::Response>` (matching `payments.list` and `payment_links.orders`) instead of a single `Response`.

## [0.1.1] - 2026-12-06

### Fixed

- `CashfreePg::Webhook.construct_event`: handle `ASCII-8BIT` raw bodies containing UTF-8 bytes without raising `Encoding::CompatibilityError`, and validate `tolerance` as a non-negative finite number.
- `CashfreePg::Response`: avoid reporting private `Kernel` or `Response` methods (such as `format` or `body`) as dynamic field readers via `respond_to?`.
- `CashfreePg::Payments#upi`: raise `ArgumentError` instead of `NoMethodError` for non-symbolizable channels, prevent `options` from overriding `channel` or `upi_id`, and reject whitespace-only `payment_session_id` strings.
- `CashfreePg::Client`: validate `environment` even when `base_url` is overridden, validate `base_url` as an HTTPS URI with a host, and require positive finite timeouts.
- `CashfreePg::Request`: scrub `client_secret` from `code` and `type` error fields, reject `..` / `%2e%2e` path traversal segments, and map `Errno::ETIMEDOUT`, `Errno::ECONNRESET`, and `EOFError` to `TimeoutError` / `ConnectionError`.
- `CashfreePg::Refunds#list`: raise `APIError` when Cashfree returns a non-array payload.

### Changed

- `CashfreePg::Client` and `CashfreePg::Request`: cache frozen base headers on the client instead of rebuilding static header hashes on every request.
- `CashfreePg::Money`: avoid re-wrapping `BigDecimal` values during coercion.

## [0.1.0] - 2026-10-26

### Added

- `CashfreePg::Client`: one instance per merchant, sandbox or production, pinned API version `2025-01-01`, client secret hidden in `inspect`, `to_s`, `pp` and error messages.
- HTTPS only, TLS verified, no redirects, no request logging and no automatic retries. A timed-out POST raises `TimeoutError` telling you to fetch before retrying.
- Typed errors for HTTP 400, 401, 403, 404, 409, 422, 429 and 5xx, plus `ConnectionError` and `TimeoutError`, each with the Cashfree request id.
- Exact amounts: String, Integer or BigDecimal in, two-decimal JSON numbers out, BigDecimal back. A Float amount warns.
- Orders: create (with an optional idempotency key), fetch and terminate.
- Payments: list, fetch, and capture or void a pre-authorised payment.
- UPI on the order session: intent, QR and collect, without sending the client secret.
- Refunds: create with your own `refund_id`, fetch and list.
- Payment links: create, fetch, cancel, and list the orders a link created (needed to refund a link payment).
- `docs/api.md`: every method with its Cashfree endpoint and reference link.
- No telemetry: the gem sends nothing except the Cashfree calls you make.
- Webhook verification with `CashfreePg::Webhook.construct_event`: raw body, constant-time signature check, optional timestamp window, and `SignatureVerificationError` for anything that cannot be trusted, including a missing secret.
- Ruby 3.3 or newer. Faraday 2 is the only runtime dependency.
