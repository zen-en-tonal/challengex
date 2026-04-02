defmodule Challengex.Plug do
  @moduledoc """
  A Plug middleware that enforces Proof-of-Work on every request.

  ## Options

    * `:secret` — HMAC secret (binary). Required unless `:secrets` is given.
    * `:secrets` — List of HMAC secrets for key rotation (tried in order). Required unless `:secret` is given.
    * `:difficulty` — Leading zero bits required in the PoW hash (default: `20`).
    * `:k` — Number of valid solutions required (default: `1`).
    * `:ttl` — Challenge lifetime in seconds (default: `60`).

  ## Protocol

  Requests **without** `X-Challenge` / `X-Solution` headers receive:

      HTTP 401
      X-Challenge: <base64-encoded challenge>

  Requests **with** valid headers pass through to the next plug.
  Invalid headers receive a fresh 401 challenge (no error details leaked).

  ## Example

      plug Challengex.Plug, secret: "my_secret", difficulty: 20, k: 2, ttl: 60
  """

  @behaviour Plug

  alias Challengex.{Challenge, Verifier}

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
      ttl: Keyword.get(opts, :ttl, 60)
    }
  end

  @impl Plug
  def call(conn, config) do
    challenge_header = get_header(conn, "x-challenge")
    solution_header = get_header(conn, "x-solution")

    if challenge_header && solution_header do
      case Verifier.verify(challenge_header, solution_header, config.secrets) do
        :ok -> conn
        {:error, _} -> issue_challenge(conn, config)
      end
    else
      issue_challenge(conn, config)
    end
  end

  defp get_header(conn, name) do
    case Plug.Conn.get_req_header(conn, name) do
      [value | _] -> value
      [] -> nil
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
end
