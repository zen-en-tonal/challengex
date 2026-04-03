defmodule Challengex.Plug do
  @moduledoc """
  A Plug middleware that enforces Proof-of-Work on every request.

  ## Flow

  1. If a valid receipt is found (header or cookie) → pass through immediately.
     The decoded receipt is assigned to `conn.assigns.pow_receipt`.
  2. If `x-challenge` + `x-solution` headers are present and valid → mint a receipt,
     write it to both the `x-challengex-receipt` response header and a cookie, and
     pass through. `conn.assigns.pow_receipt` is also set.
  3. Otherwise → respond `HTTP 401` with a fresh `x-challenge` header.

  Receipt lookup order: `x-challengex-receipt` request header → cookie.

  ## Options

    * `:secret` — HMAC secret (binary), a 0-arity function, or an `{m, f, a}`
      MFA tuple that returns a binary at request time. Required unless `:secrets`
      is given. Using a function or MFA defers resolution to runtime, allowing
      secrets to be loaded from environment variables or application config without
      baking them in at compile time.
    * `:secrets` — List of HMAC secrets for key rotation (tried in order), a
      0-arity function, or an MFA tuple that returns such a list at request time.
      Required unless `:secret` is given.
    * `:difficulty` — Leading zero bits required in the PoW hash (default: `20`),
      or a module implementing `Challengex.Difficulty` for request-aware difficulty.
    * `:k` — Number of valid solutions required (default: `1`).
    * `:ttl` — Challenge lifetime in seconds (default: `60`).
    * `:receipt_ttl` — Receipt lifetime in seconds (default: `300`).
    * `:cookie_name` — Cookie name for the receipt (default: `"pow_receipt"`).
    * `:cookie_secure` — Set the `Secure` flag on the cookie (default: `false`).
    * `:cookie_http_only` — Set the `HttpOnly` flag on the cookie (default: `true`).
    * `:cookie_same_site` — `SameSite` attribute: `"Lax"`, `"Strict"`, or `"None"` (default: `"Lax"`).

  ## `conn.assigns.pow_receipt`

  On every passing request, `conn.assigns.pow_receipt` is set to a
  `%Challengex.Receipt{}` struct with the following fields:

    * `:difficulty` — PoW difficulty that was satisfied
    * `:k` — number of valid solutions that were found
    * `:issued_at` — UNIX timestamp in seconds
    * `:expires_at` — UNIX timestamp in seconds

  Application code can read these fields to make its own access-control decisions.

  ## Example

      plug Challengex.Plug,
        secret: "my_secret",
        difficulty: 20,
        k: 2,
        ttl: 60,
        receipt_ttl: 300,
        cookie_name: "pow_receipt",
        cookie_secure: true,
        cookie_same_site: "Strict"

      # Runtime secret from environment variable (deferred to call time)
      plug Challengex.Plug,
        secret: {System, :fetch_env!, ["POW_SECRET"]},
        difficulty: 20

      # Runtime secret via 0-arity function
      plug Challengex.Plug,
        secret: fn -> Application.fetch_env!(:my_app, :pow_secret) end,
        difficulty: 20

      # Key rotation
      plug Challengex.Plug, secrets: ["current", "previous"], receipt_ttl: 120

      # Request-aware difficulty
      plug Challengex.Plug, secret: "my_secret", difficulty: MyApp.PowDifficulty
  """

  @behaviour Plug

  alias Challengex.Gate

  @impl Plug
  def init(opts), do: Gate.init(opts)

  @impl Plug
  def call(conn, config) do
    case Gate.call(conn, config) do
      {:ok, conn} ->
        conn

      {:challenge, conn, challenge_b64} ->
        conn
        |> Plug.Conn.put_resp_header("x-challenge", challenge_b64)
        |> Plug.Conn.send_resp(401, "")
        |> Plug.Conn.halt()
    end
  end
end
