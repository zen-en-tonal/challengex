defmodule Challengex.Puzzle do
  @moduledoc """
  A time-bound, parameterized PoW puzzle.

  Wire format (big-endian, 25 bytes):

      <<version::8, difficulty::32, k::32, expires_at::64, nonce::64>>
  """

  @current_version 1
  @byte_size 25

  defstruct [:version, :difficulty, :k, :expires_at, :nonce]

  @type t :: %__MODULE__{
          version: non_neg_integer(),
          difficulty: non_neg_integer(),
          k: pos_integer(),
          expires_at: non_neg_integer(),
          nonce: non_neg_integer()
        }

  @doc "Creates a new puzzle with a random nonce and expiry of `ttl` seconds from now."
  @spec new(difficulty :: non_neg_integer(), k :: pos_integer(), ttl :: pos_integer()) :: t()
  def new(difficulty, k, ttl) do
    <<nonce::64>> = :crypto.strong_rand_bytes(8)

    %__MODULE__{
      version: @current_version,
      difficulty: difficulty,
      k: k,
      expires_at: System.os_time(:second) + ttl,
      nonce: nonce
    }
  end

  @doc "Encodes the puzzle to a 25-byte big-endian binary."
  @spec encode(t()) :: binary()
  def encode(%__MODULE__{
        version: version,
        difficulty: difficulty,
        k: k,
        expires_at: expires_at,
        nonce: nonce
      }) do
    <<version::8, difficulty::32, k::32, expires_at::64, nonce::64>>
  end

  @doc "Decodes a 25-byte big-endian binary into a Puzzle struct."
  @spec decode(binary()) :: {:ok, t()} | {:error, :invalid_puzzle}
  def decode(<<version::8, difficulty::32, k::32, expires_at::64, nonce::64>>)
      when byte_size(<<version::8, difficulty::32, k::32, expires_at::64, nonce::64>>) ==
             @byte_size do
    {:ok,
     %__MODULE__{
       version: version,
       difficulty: difficulty,
       k: k,
       expires_at: expires_at,
       nonce: nonce
     }}
  end

  def decode(_), do: {:error, :invalid_puzzle}

  @doc "Returns the byte size of an encoded puzzle."
  @spec byte_size() :: non_neg_integer()
  def byte_size, do: @byte_size
end
