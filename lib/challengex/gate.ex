defmodule Challengex.Gate do
  @moduledoc false

  alias Challengex.{Challenge, Receipt, Verifier}

  def init(opts) do
    difficulty = validate_difficulty_option(Keyword.get(opts, :difficulty, 20))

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

    scope = Keyword.get(opts, :scope, "")

    default_cookie_name = if scope == "", do: "pow_receipt", else: "pow_receipt_#{scope}"

    %{
      secrets: secrets,
      difficulty: difficulty,
      scope: scope,
      k: validate_positive_integer(Keyword.get(opts, :k, 1), :k),
      ttl: validate_positive_integer(Keyword.get(opts, :ttl, 60), :ttl),
      receipt_ttl: validate_positive_integer(Keyword.get(opts, :receipt_ttl, 300), :receipt_ttl),
      cookie_name: Keyword.get(opts, :cookie_name, default_cookie_name),
      cookie_secure: Keyword.get(opts, :cookie_secure, false),
      cookie_http_only: Keyword.get(opts, :cookie_http_only, true),
      cookie_same_site: Keyword.get(opts, :cookie_same_site, "Lax")
    }
  end

  def call(conn, config) do
    conn = Plug.Conn.fetch_cookies(conn)
    receipt_b64 = get_receipt_token(conn, config)
    challenge_header = get_header(conn, "x-challenge")
    solution_header = get_header(conn, "x-solution")

    cond do
      receipt_b64 ->
        verify_receipt(conn, receipt_b64, config)

      challenge_header && solution_header ->
        verify_pow(conn, challenge_header, solution_header, config)

      true ->
        issue_challenge(conn, config)
    end
  end

  defp get_receipt_token(conn, config) do
    get_header(conn, "x-challengex-receipt") || conn.cookies[config.cookie_name]
  end

  defp verify_receipt(conn, receipt_b64, config) do
    case Receipt.verify_base64(receipt_b64, config.secrets, config.scope) do
      {:ok, receipt} ->
        {:ok, Plug.Conn.assign(conn, :pow_receipt, receipt)}

      {:error, _} ->
        issue_challenge(conn, config)
    end
  end

  defp verify_pow(conn, challenge_b64, solution_b64, config) do
    case Verifier.verify(challenge_b64, solution_b64, config.secrets) do
      :ok ->
        {:ok, challenge} = Challenge.decode_base64(challenge_b64)

        receipt =
          Receipt.issue(challenge.puzzle.difficulty, challenge.puzzle.k, ttl: config.receipt_ttl)

        receipt_b64 = Receipt.encode_base64(receipt, hd(config.secrets), config.scope)

        {:ok,
         conn
         |> Plug.Conn.put_resp_header("x-challengex-receipt", receipt_b64)
         |> put_receipt_cookie(receipt_b64, config)
         |> Plug.Conn.assign(:pow_receipt, receipt)}

      {:error, _} ->
        issue_challenge(conn, config)
    end
  end

  defp put_receipt_cookie(conn, receipt_b64, config) do
    Plug.Conn.put_resp_cookie(conn, config.cookie_name, receipt_b64,
      max_age: config.receipt_ttl,
      secure: config.cookie_secure,
      http_only: config.cookie_http_only,
      same_site: config.cookie_same_site
    )
  end

  defp issue_challenge(conn, config) do
    difficulty = resolve_difficulty(conn, config)

    challenge =
      Challenge.issue(hd(config.secrets),
        difficulty: difficulty,
        k: config.k,
        ttl: config.ttl
      )

    {:challenge, conn, Challenge.encode_base64(challenge)}
  end

  defp get_header(conn, name) do
    case Plug.Conn.get_req_header(conn, name) do
      [value | _] -> value
      [] -> nil
    end
  end

  defp resolve_difficulty(_conn, %{difficulty: difficulty}) when is_integer(difficulty),
    do: difficulty

  defp resolve_difficulty(conn, %{difficulty: module}) when is_atom(module) do
    module
    |> apply(:difficulty, [conn])
    |> validate_resolved_difficulty(module)
  end

  defp validate_difficulty_option(difficulty) when is_integer(difficulty) do
    validate_difficulty(
      difficulty,
      ":difficulty must be an integer in 1..256 or a module implementing Challengex.Difficulty"
    )
  end

  defp validate_difficulty_option(module) when is_atom(module) do
    if Code.ensure_loaded?(module) and function_exported?(module, :difficulty, 1) do
      module
    else
      raise ArgumentError,
            ":difficulty module must export difficulty/1 and implement Challengex.Difficulty"
    end
  end

  defp validate_difficulty_option(_) do
    raise ArgumentError,
          ":difficulty must be an integer in 1..256 or a module implementing Challengex.Difficulty"
  end

  defp validate_resolved_difficulty(difficulty, module) do
    validate_difficulty(
      difficulty,
      "#{inspect(module)}.difficulty/1 must return an integer in 1..256"
    )
  end

  defp validate_difficulty(difficulty, error_message) do
    if is_integer(difficulty) and difficulty in 1..256 do
      difficulty
    else
      raise ArgumentError, error_message
    end
  end

  defp validate_positive_integer(value, _name) when is_integer(value) and value > 0, do: value

  defp validate_positive_integer(_, name) do
    raise ArgumentError, "#{name} must be a positive integer"
  end
end
