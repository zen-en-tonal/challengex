defmodule Challengex.Challenge do
  @moduledoc """
  A signed, time-bound challenge: `Puzzle || MAC`.

  MAC = first 16 bytes of HMAC-SHA256(secret, encoded_puzzle)

  Wire format (big-endian, 41 bytes):

      <<puzzle::binary-25, mac::binary-16>>
  """

  alias Challengex.Puzzle

  @mac_size 16
  @total_size Puzzle.byte_size() + @mac_size

  defstruct [:puzzle, :mac]

  @type t :: %__MODULE__{puzzle: Puzzle.t(), mac: binary()}

  @doc """
  Issues a new Challenge from the given options and secret.

  Options: `difficulty`, `k`, `ttl`.
  """
  @spec issue(secret :: binary(), opts :: keyword()) :: t()
  def issue(secret, opts \\ []) do
    difficulty = Keyword.get(opts, :difficulty, 20)
    k = Keyword.get(opts, :k, 1)
    ttl = Keyword.get(opts, :ttl, 60)

    puzzle = Puzzle.new(difficulty, k, ttl)
    mac = compute_mac(secret, puzzle)
    %__MODULE__{puzzle: puzzle, mac: mac}
  end

  @doc "Encodes the challenge to a 41-byte binary."
  @spec encode(t()) :: binary()
  def encode(%__MODULE__{puzzle: puzzle, mac: mac}) do
    Puzzle.encode(puzzle) <> mac
  end

  @doc "Encodes the challenge to a Base64-encoded string."
  @spec encode_base64(t()) :: String.t()
  def encode_base64(challenge), do: Base.encode64(encode(challenge))

  @doc "Decodes a 41-byte binary into a Challenge struct."
  @spec decode(binary()) :: {:ok, t()} | {:error, :invalid_challenge}
  def decode(<<puzzle_bytes::binary-size(25), mac::binary-size(16)>>)
      when byte_size(<<puzzle_bytes::binary-size(25), mac::binary-size(16)>>) == @total_size do
    case Puzzle.decode(puzzle_bytes) do
      {:ok, puzzle} -> {:ok, %__MODULE__{puzzle: puzzle, mac: mac}}
      {:error, _} -> {:error, :invalid_challenge}
    end
  end

  def decode(_), do: {:error, :invalid_challenge}

  @doc "Decodes a Base64 string into a Challenge struct."
  @spec decode_base64(String.t()) :: {:ok, t()} | {:error, :invalid_challenge}
  def decode_base64(b64) do
    case Base.decode64(b64) do
      {:ok, binary} -> decode(binary)
      :error -> {:error, :invalid_challenge}
    end
  end

  @doc """
  Verifies the MAC on a challenge against a list of secrets (key rotation).
  Returns `{:ok, challenge}` on first match, `{:error, :bad_mac}` if none match.
  """
  @spec verify_mac(t(), secrets :: [binary()]) :: {:ok, t()} | {:error, :bad_mac}
  def verify_mac(%__MODULE__{puzzle: puzzle, mac: received_mac} = challenge, secrets)
      when is_list(secrets) do
    expected_macs = Enum.map(secrets, &compute_mac(&1, puzzle))

    if Enum.any?(expected_macs, &constant_time_compare(&1, received_mac)) do
      {:ok, challenge}
    else
      {:error, :bad_mac}
    end
  end

  defp compute_mac(secret, puzzle) do
    puzzle_bytes = Puzzle.encode(puzzle)
    full_mac = :crypto.mac(:hmac, :sha256, secret, puzzle_bytes)
    binary_part(full_mac, 0, @mac_size)
  end

  defp constant_time_compare(a, b) when byte_size(a) == byte_size(b) do
    :crypto.hash_equals(a, b)
  end

  defp constant_time_compare(_, _), do: false
end
