defmodule Challengex.Plug do
  @moduledoc """
  A Plug middleware that enforces Proof-of-Work on every request.

  ## Flow

  1. If a valid `x-challengex-receipt` header is present → pass through immediately.
     The decoded receipt is assigned to `conn.assigns.pow_receipt`.
  2. If `x-challenge` + `x-solution` headers are present and valid → mint a receipt,
     set it in the `x-challengex-receipt` response header, and pass through.
     The newly issued receipt is also assigned to `conn.assigns.pow_receipt`.
  3. Otherwise → respond `HTTP 401` with a fresh `x-challenge` header.

  ## Options

    * `:secret` — HMAC secret (binary). Required unless `:secrets` is given.
    * `:secrets` — List of HMAC secrets for key rotation (tried in order). Required unless `:secret` is given.
    * `:difficulty` — Leading zero bits required in the PoW hash (default: `20`).
    * `:k` — Number of valid solutions required (default: `1`).
    * `:ttl` — Challenge lifetime in seconds (default: `60`).
    * `:receipt_ttl` — Receipt lifetime in seconds (default: `300`).

  ## `conn.assigns.pow_receipt`

  On every passing request, `conn.assigns.pow_receipt` is set to a
  `%Challengex.Receipt{}` struct with the following fields:

    * `:difficulty` — PoW difficulty that was satisfied
    * `:k` — number of valid solutions that were found
    * `:issued_at` — UNIX timestamp in seconds
    * `:expires_at` — UNIX timestamp in seconds

  Application code can read these fields to make its own access-control decisions.

  ## Example

      plug Challengex.Plug, secret: "my_secret", difficulty: 20, k: 2, ttl: 60

      # Key rotation
      plug Challengex.Plug, secrets: ["current", "previous"], receipt_ttl: 120
  """

  @behaviour Plug

  alias Challengex.{Challenge, Receipt, Verifier}

  @impl Plug
  def init(opts) do
    secrets =
      cond do
        Keyword.has_key?(opts, :secrets) ->
          secrets = Keyword.fetch!(opts, :secrets)
          unless is_list(secrets) and Enum.all?(secrets, &is_binary/1) do
            raise ArgumentError, ":secrets must be a list of binaries"
          end
          secrets

        Keyword.has_key?(opts, :secret) ->
          secret = Keyword.fetch!(opts, :secret)
          unless is_binary(secret), do: raise(ArgumentError, ":secret must be a binary")
          [secret]

        true ->
          raise ArgumentError, "Challengex.Plug requires :secret or :secrets option"
      end

    %{
      secrets: secrets,
      difficulty: Keyword.get(opts, :difficulty, 20),
      k: Keyword.get(opts, :k, 1),
      ttl: Keyword.get(opts, :ttl, 60),
      receipt_ttl: Keyword.get(opts, :receipt_ttl, 300)
    }
  end

  @impl Plug
  def call(conn, config) do
    receipt_header = get_header(conn, "x-challengex-receipt")
    challenge_header = get_header(conn, "x-challenge")
    solution_header = get_header(conn, "x-solution")

    cond do
      receipt_header ->
        verify_receipt(conn, receipt_header, config)

      challenge_header && solution_header ->
        verify_pow(conn, challenge_header, solution_header, config)

      true ->
        issue_challenge(conn, config)
    end
  end

  # ── private ──────────────────────────────────────────────────────────────────

  defp verify_receipt(conn, receipt_b64, config) do
    case Receipt.verify_base64(receipt_b64, config.secrets) do
      {:ok, receipt} ->
        Plug.Conn.assign(conn, :pow_receipt, receipt)

      {:error, _} ->
        issue_challenge(conn, config)
    end
  end

  defp verify_pow(conn, challenge_b64, solution_b64, config) do
    case Verifier.verify(challenge_b64, solution_b64, config.secrets) do
      :ok ->
        receipt = Receipt.issue(config.difficulty, config.k, ttl: config.receipt_ttl)
        receipt_b64 = Receipt.encode_base64(receipt, hd(config.secrets))

        conn
        |> Plug.Conn.put_resp_header("x-challengex-receipt", receipt_b64)
        |> Plug.Conn.assign(:pow_receipt, receipt)

      {:error, _} ->
        issue_challenge(conn, config)
    end
  end

  defp issue_challenge(conn, config) do
    challenge =
      Challenge.issue(hd(config.secrets),
        difficulty: config.difficulty,
        k: config.k,
        ttl: config.ttl
      )

    conn
    |> Plug.Conn.put_resp_header("x-challenge", Challenge.encode_base64(challenge))
    |> Plug.Conn.send_resp(401, "")
    |> Plug.Conn.halt()
  end

  defp get_header(conn, name) do
    case Plug.Conn.get_req_header(conn, name) do
      [value | _] -> value
      [] -> nil
    end
  end
end
