# Challengex

Challengex is a stateless Proof-of-Work gate for Elixir Plug pipelines.

It issues signed, time-bound challenges, verifies submitted solutions, and mints short-lived signed receipts after successful work. The library stays policy-free: it proves work was done, and your application decides what that means.

## Features

- stateless challenge verification
- signed PoW receipts for follow-up requests
- receipt delivery via header and cookie
- key rotation with multiple verification secrets
- request-aware difficulty via `Plug.Conn`

## Installation

Add `challengex` to your dependencies:

```elixir
def deps do
  [
    {:challengex, "~> 0.1.0"}
  ]
end
```

## Plug flow

`Challengex.Plug` handles requests in three stages:

1. A valid `x-challengex-receipt` request header or configured receipt cookie passes immediately.
2. A valid `x-challenge` and `x-solution` pair passes, mints a receipt, and returns it in the response header and cookie.
3. Any other request gets `401 Unauthorized` with a fresh `x-challenge` header.

Verified receipts are exposed as `conn.assigns.pow_receipt`.

## Basic usage

```elixir
plug Challengex.Plug,
  secret: "my_hmac_secret",
  difficulty: 20,
  k: 1,
  ttl: 60,
  receipt_ttl: 300
```

## Dynamic difficulty

You can configure `:difficulty` as either an integer or a module implementing `Challengex.Difficulty`.

```elixir
defmodule MyApp.PowDifficulty do
  @behaviour Challengex.Difficulty

  @impl true
  def difficulty(%Plug.Conn{request_path: "/expensive"}), do: 22
  def difficulty(_conn), do: 18
end

plug Challengex.Plug,
  secret: "my_hmac_secret",
  difficulty: MyApp.PowDifficulty,
  k: 1,
  ttl: 60
```

The callback receives the current `Plug.Conn` and must return an integer in `1..256`.

## Receipt behavior

Receipts are signed, short-lived attestations that include the verified challenge difficulty and `k`.

Challengex does not interpret receipts as authorization. Downstream plugs or application code should read `conn.assigns.pow_receipt` and apply their own policy.

## Plug options

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `:secret` | binary | — | Current HMAC secret |
| `:secrets` | list(binary) | — | Secrets for key rotation |
| `:difficulty` | pos_integer \| module() | `20` | Static difficulty or request-aware difficulty module |
| `:k` | pos_integer | `1` | Number of required valid solutions |
| `:ttl` | pos_integer | `60` | Challenge lifetime in seconds |
| `:receipt_ttl` | pos_integer | `300` | Receipt lifetime in seconds |
| `:cookie_name` | binary | `"pow_receipt"` | Receipt cookie name |
| `:cookie_secure` | boolean | `false` | Sets the cookie `Secure` flag |
| `:cookie_http_only` | boolean | `true` | Sets the cookie `HttpOnly` flag |
| `:cookie_same_site` | binary | `"Lax"` | Sets the cookie `SameSite` attribute |

Exactly one of `:secret` or `:secrets` is required.

## Public API

The top-level `Challengex` module exposes helpers for custom integrations and tests:

- `issue_challenge/2`
- `verify/3`
- `issue_receipt/4`
- `verify_receipt/2`

## Notes

- Challenges and receipts are replayable within their TTL because the system is stateless by design.
- New challenges and receipts are always signed with the first configured secret.
- Receipts are checked before challenge headers when both are present.
