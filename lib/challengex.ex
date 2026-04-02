defmodule Challengex do
  @moduledoc """
  Challengex — a stateless Proof-of-Work gate for Elixir Plug pipelines.

  ## Usage

  Add the plug to your pipeline:

      plug Challengex.Plug, secret: "my_hmac_secret", difficulty: 20, k: 1, ttl: 60

  Clients that do not supply valid `X-Challenge` / `X-Solution` headers will
  receive an `HTTP 401` response with an `X-Challenge` header containing a
  Base64-encoded puzzle they must solve before retrying.

  ## Public API

  This module exposes convenience functions for issuing and verifying challenges
  outside of the Plug pipeline (e.g. for testing or custom integrations).
  """

  alias Challengex.{Challenge, Verifier}

  @doc """
  Issues a new Base64-encoded challenge string.

  ## Options

    * `:difficulty` — PoW difficulty (default: `20`)
    * `:k` — number of required solutions (default: `1`)
    * `:ttl` — seconds until expiry (default: `60`)
  """
  @spec issue_challenge(secret :: binary(), opts :: keyword()) :: String.t()
  def issue_challenge(secret, opts \\ []) do
    secret |> Challenge.issue(opts) |> Challenge.encode_base64()
  end

  @doc """
  Verifies a Base64-encoded challenge/solution pair.

  Accepts a single secret or a list of secrets for key rotation.

  Returns `:ok` or `{:error, reason}` where reason is one of:
  `:invalid_challenge`, `:bad_mac`, `:expired`, `:invalid_solution_set`,
  `:insufficient_solutions`.
  """
  @spec verify(challenge_b64 :: String.t(), solution_b64 :: String.t(), secrets :: binary() | [binary()]) ::
          :ok | {:error, atom()}
  def verify(challenge_b64, solution_b64, secret) when is_binary(secret) do
    Verifier.verify(challenge_b64, solution_b64, [secret])
  end

  def verify(challenge_b64, solution_b64, secrets) when is_list(secrets) do
    Verifier.verify(challenge_b64, solution_b64, secrets)
  end
end
