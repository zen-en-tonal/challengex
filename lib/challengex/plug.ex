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

    * `:otp_app` — OTP application name. When provided, configuration is read at
      runtime from `Application.get_env(otp_app, Challengex.Plug, [])`. Any options
      passed directly to the plug override the application config. This allows
      secrets and other settings to be set via `config/runtime.exs` so they are
      resolved at boot time rather than compile time.
    * `:secret` — HMAC secret (binary). Required unless `:secrets` is given.
    * `:secrets` — List of HMAC secrets for key rotation (tried in order). Required unless `:secret` is given.
    * `:difficulty` — Leading zero bits required in the PoW hash (default: `20`),
      or a module implementing `Challengex.Difficulty` for request-aware difficulty.
    * `:k` — Number of valid solutions required (default: `1`).
    * `:ttl` — Challenge lifetime in seconds (default: `60`).
    * `:receipt_ttl` — Receipt lifetime in seconds (default: `300`).
    * `:cookie_name` — Cookie name for the receipt (default: `"pow_receipt"`, or
      `"pow_receipt_<scope>"` when `:scope` is set and `:cookie_name` is not).
    * `:cookie_secure` — Set the `Secure` flag on the cookie (default: `false`).
    * `:cookie_http_only` — Set the `HttpOnly` flag on the cookie (default: `true`).
    * `:cookie_same_site` — `SameSite` attribute: `"Lax"`, `"Strict"`, or `"None"` (default: `"Lax"`).
    * `:scope` — Binary string that scopes the receipt HMAC and (unless `:cookie_name`
      is set explicitly) the cookie name. Use distinct scopes whenever two plug
      instances protect different gates in the same application so that a receipt
      from one gate cannot satisfy the other. Defaults to `""` (no scope).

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

      # Key rotation
      plug Challengex.Plug, secrets: ["current", "previous"], receipt_ttl: 120

      # Request-aware difficulty
      plug Challengex.Plug, secret: "my_secret", difficulty: MyApp.PowDifficulty

      # Runtime configuration via application config
      # In config/runtime.exs:
      #   config :my_app, Challengex.Plug, secret: System.fetch_env!("POW_SECRET")
      plug Challengex.Plug, otp_app: :my_app
  """

  @behaviour Plug

  alias Challengex.Gate

  @impl Plug
  def init(opts) do
    case Keyword.pop(opts, :otp_app) do
      {nil, opts} -> Gate.init(opts)
      {otp_app, remaining_opts} -> {:otp_app, otp_app, remaining_opts}
    end
  end

  @impl Plug
  def call(conn, {:otp_app, otp_app, static_opts}) do
    app_opts = Application.get_env(otp_app, __MODULE__, [])
    config = Gate.init(Keyword.merge(app_opts, static_opts))
    do_call(conn, config)
  end

  def call(conn, config) do
    do_call(conn, config)
  end

  defp do_call(conn, config) do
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
