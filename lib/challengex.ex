defmodule Challengex do
  @moduledoc """
  Challengex — a stateless Proof-of-Work gate for Elixir Plug pipelines.

  ## Usage

  Add the plug to your pipeline:

      plug Challengex.Plug, secret: "my_hmac_secret", difficulty: 20, k: 1, ttl: 60

      plug Challengex.Plug, secret: "my_hmac_secret", difficulty: MyApp.PowDifficulty

  ### Flow

  1. Request with a valid `x-challengex-receipt` header → passes through immediately.
     `conn.assigns.pow_receipt` is set to a `%Challengex.Receipt{}` struct.

  2. Request with valid `x-challenge` + `x-solution` headers → PoW verified, receipt
     minted and returned in `x-challengex-receipt` response header. Passes through.

  3. Otherwise → `HTTP 401` with a fresh `x-challenge` header.

  ## Receipt

  The receipt is a signed, time-bound PoW attestation. It carries proof metadata only.
  Application code reads `conn.assigns.pow_receipt` and decides what to do with it.

  ## Public API

  This module exposes convenience functions for testing or custom integrations.
  """

  alias Challengex.{Challenge, Receipt, Verifier}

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
  @spec verify(
          challenge_b64 :: String.t(),
          solution_b64 :: String.t(),
          secrets :: binary() | [binary()]
        ) ::
          :ok | {:error, atom()}
  def verify(challenge_b64, solution_b64, secret) when is_binary(secret) do
    Verifier.verify(challenge_b64, solution_b64, [secret])
  end

  def verify(challenge_b64, solution_b64, secrets) when is_list(secrets) do
    Verifier.verify(challenge_b64, solution_b64, secrets)
  end

  @doc """
  Issues a new Base64-encoded receipt attesting that PoW with the given difficulty
  and k was satisfied.

  ## Options

    * `:ttl` — receipt lifetime in seconds (default: `300`)
  """
  @spec issue_receipt(
          secret :: binary(),
          difficulty :: non_neg_integer(),
          k :: pos_integer(),
          opts :: keyword()
        ) :: String.t()
  def issue_receipt(secret, difficulty, k, opts \\ []) do
    difficulty
    |> Receipt.issue(k, opts)
    |> Receipt.encode_base64(secret)
  end

  @doc """
  Verifies a Base64-encoded receipt.

  Accepts a single secret or a list of secrets for key rotation.

  Returns `{:ok, receipt}` or `{:error, reason}` where reason is one of:
  `:invalid_receipt`, `:bad_mac`, `:expired`.
  """
  @spec verify_receipt(receipt_b64 :: String.t(), secrets :: binary() | [binary()]) ::
          {:ok, Receipt.t()} | {:error, atom()}
  def verify_receipt(receipt_b64, secret) when is_binary(secret) do
    Receipt.verify_base64(receipt_b64, [secret])
  end

  def verify_receipt(receipt_b64, secrets) when is_list(secrets) do
    Receipt.verify_base64(receipt_b64, secrets)
  end
end
