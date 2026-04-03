# Challengex

Challengex is a stateless Proof-of-Work gate for Elixir Plug pipelines.

It issues signed, time-bound challenges, verifies submitted solutions, and mints short-lived signed receipts after successful work. The library stays policy-free: it proves work was done, and your application decides what that means.

## Features

- stateless challenge verification
- signed PoW receipts for follow-up requests
- receipt delivery via header and cookie
- key rotation with multiple verification secrets
- request-aware difficulty via `Plug.Conn`
- optional browser challenge page with automatic solver-script injection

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

## Browser challenge page

For browser-facing HTML routes, Challengex also ships
`Challengex.ChallengePagePlug`.

It uses the same receipt/challenge verification flow as `Challengex.Plug`, but
when a request needs proof-of-work it returns an interstitial HTML page instead
of an empty `401`. Your application can fully own that page's markup and
styling; Challengex injects the browser solver script automatically, retries the
request with `x-challenge` and `x-solution`, stores the minted receipt cookie,
and reloads the original page automatically.

```elixir
plug Challengex.ChallengePagePlug,
  secret: "my_hmac_secret",
  difficulty: 20,
  k: 1,
  ttl: 60,
  receipt_ttl: 300
```

This plug is best suited to HTML `GET` page loads. For APIs, XHR clients, or
custom browser integrations, keep using `Challengex.Plug`.

By default it renders a built-in HEEx page, but you can replace the page
entirely with your own renderer:

```elixir
defmodule MyAppWeb.PowChallengeHTML do
  use Phoenix.Component

  def page(assigns) do
    ~H"""
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <title>One moment...</title>
      </head>
      <body>
        <main class="mx-auto max-w-xl py-24">
          <h1>Checking your browser before continuing</h1>
          <p data-challengex-status>Preparing verification…</p>
          <p data-challengex-detail>Please wait a moment.</p>
          <button data-challengex-retry hidden>Retry</button>
        </main>
      </body>
    </html>
    """
  end
end

plug Challengex.ChallengePagePlug,
  secret: "my_hmac_secret",
  renderer: {MyAppWeb.PowChallengeHTML, :page}
```

The custom renderer receives assigns including:

- `@conn`
- `@challenge_b64`
- `@title`, `@heading`, `@message`, `@styles`, and `@default_styles`

The solver script is injected automatically before `</body>` when present.
Optional status hooks recognized by the script:

- `data-challengex-status`
- `data-challengex-detail`
- `data-challengex-retry`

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
| `:secret` | `binary \| (-> binary) \| {m, f, a}` | — | Current HMAC secret; a 0-arity function or MFA tuple is called at request time, enabling runtime resolution from environment variables or application config |
| `:secrets` | `[binary] \| (-> [binary]) \| {m, f, a}` | — | Secrets for key rotation; a 0-arity function or MFA tuple is called at request time |
| `:difficulty` | pos_integer \| module() | `20` | Static difficulty or request-aware difficulty module |
| `:k` | pos_integer | `1` | Number of required valid solutions |
| `:ttl` | pos_integer | `60` | Challenge lifetime in seconds |
| `:receipt_ttl` | pos_integer | `300` | Receipt lifetime in seconds |
| `:cookie_name` | binary | `"pow_receipt"` | Receipt cookie name |
| `:cookie_secure` | boolean | `false` | Sets the cookie `Secure` flag |
| `:cookie_http_only` | boolean | `true` | Sets the cookie `HttpOnly` flag |
| `:cookie_same_site` | binary | `"Lax"` | Sets the cookie `SameSite` attribute |

Exactly one of `:secret` or `:secrets` is required.

Using a function or MFA for `:secret`/`:secrets` defers resolution to request time. This lets you load secrets from environment variables (e.g. `System.fetch_env!/1`) or application config (`Application.fetch_env!/2`) without baking them in at compile time:

```elixir
plug Challengex.Plug,
  secret: {System, :fetch_env!, ["POW_HMAC_SECRET"]},
  difficulty: 20
```

`Challengex.ChallengePagePlug` accepts the same options plus:

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `:renderer` | `fun((assigns) -> rendered)` \| `{module, function}` | `{Challengex.ChallengePageHTML, :challenge_page}` | Custom page renderer; solver script is injected automatically |
| `:title` | binary | `"Verifying your browser"` | `<title>` for the default renderer |
| `:heading` | binary | `"Checking your browser before accessing this page."` | Main heading for the default renderer |
| `:message` | binary | `"This page is protected by a proof-of-work challenge. Your browser will continue automatically."` | Supporting body text for the default renderer |
| `:styles` | binary | `""` | Extra CSS for the default renderer |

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
