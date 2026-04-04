defmodule Challengex.Receipt do
  @moduledoc """
  A signed, short-lived PoW attestation issued after a client passes verification.

  The receipt carries proof metadata only — it makes no claims about application
  policy. Downstream plugs and application code decide what a verified receipt means.

  ## Wire format (big-endian)

  ### Receipt body (32 bytes)

      <<version::8, difficulty::32, k::32, issued_at::64, expires_at::64, token_nonce::64>>

  ### Signed receipt (48 bytes)

      <<receipt_body::binary-32, mac::binary-16>>

  MAC = first 16 bytes of HMAC-SHA256(secret, receipt_body)

  ## Fields

  | Field         | Type   | Description                               |
  |-------------- |--------|-------------------------------------------|
  | `version`     | uint8  | Protocol version. Currently always `1`.   |
  | `difficulty`  | uint32 | PoW difficulty that was satisfied          |
  | `k`           | uint32 | Number of valid solutions that were found |
  | `issued_at`   | uint64 | UNIX timestamp in seconds                 |
  | `expires_at`  | uint64 | UNIX timestamp in seconds                 |
  | `token_nonce` | uint64 | Cryptographically random value            |
  """

  @current_version 1
  @body_size 33
  @mac_size 16
  @total_size @body_size + @mac_size

  defstruct [:version, :difficulty, :k, :issued_at, :expires_at, :token_nonce]

  @type t :: %__MODULE__{
          version: non_neg_integer(),
          difficulty: non_neg_integer(),
          k: pos_integer(),
          issued_at: non_neg_integer(),
          expires_at: non_neg_integer(),
          token_nonce: non_neg_integer()
        }

  @doc """
  Issues a new receipt attesting that PoW with the given difficulty and k was satisfied.

  Options:
    * `:ttl` — receipt lifetime in seconds (default: `300`)
  """
  @spec issue(difficulty :: non_neg_integer(), k :: pos_integer(), opts :: keyword()) :: t()
  def issue(difficulty, k, opts \\ []) do
    ttl = Keyword.get(opts, :ttl, 300)
    now = System.os_time(:second)
    <<token_nonce::64>> = :crypto.strong_rand_bytes(8)

    %__MODULE__{
      version: @current_version,
      difficulty: difficulty,
      k: k,
      issued_at: now,
      expires_at: now + ttl,
      token_nonce: token_nonce
    }
  end

  @doc """
  Returns a new receipt with `expires_at` extended by `extra_seconds`.

  The returned receipt must be re-signed with `encode_base64/2`.
  """
  @spec extend_expires(t(), extra_seconds :: non_neg_integer()) :: t()
  def extend_expires(%__MODULE__{} = receipt, extra_seconds) when extra_seconds >= 0 do
    %{receipt | expires_at: receipt.expires_at + extra_seconds}
  end

  @doc """
  Returns a new receipt that will always fail expiry checks.

  Sets `expires_at` to `0`, causing `verify_base64/2` to return
  `{:error, :expired}`. The returned receipt must be re-signed with
  `encode_base64/2`.
  """
  @spec disable(t()) :: t()
  def disable(%__MODULE__{} = receipt), do: %{receipt | expires_at: 0}

  @doc "Encodes the receipt and its MAC to a 48-byte binary."
  @spec encode(t(), secret :: binary()) :: binary()
  def encode(receipt, secret), do: encode(receipt, secret, "")

  @doc "Encodes the receipt and its MAC to a 48-byte binary, scoped to `scope`."
  @spec encode(t(), secret :: binary(), scope :: binary()) :: binary()
  def encode(receipt, secret, scope) do
    body = encode_body(receipt)
    mac = compute_mac(secret, body, scope)
    body <> mac
  end

  @doc "Encodes a signed receipt to a Base64 string."
  @spec encode_base64(t(), secret :: binary()) :: String.t()
  def encode_base64(receipt, secret), do: encode_base64(receipt, secret, "")

  @doc "Encodes a signed receipt to a Base64 string, scoped to `scope`."
  @spec encode_base64(t(), secret :: binary(), scope :: binary()) :: String.t()
  def encode_base64(receipt, secret, scope), do: Base.encode64(encode(receipt, secret, scope))

  @doc """
  Decodes and verifies a Base64 receipt string against a list of secrets.

  Returns `{:ok, receipt}` or `{:error, reason}`.
  """
  @spec verify_base64(String.t(), secrets :: [binary()]) ::
          {:ok, t()} | {:error, atom()}
  def verify_base64(b64, secrets), do: verify_base64(b64, secrets, "")

  @doc """
  Decodes and verifies a scoped Base64 receipt string against a list of secrets.

  `scope` must match the value used when the receipt was signed with `encode_base64/3`.
  Returns `{:ok, receipt}` or `{:error, reason}`.
  """
  @spec verify_base64(String.t(), secrets :: [binary()], scope :: binary()) ::
          {:ok, t()} | {:error, atom()}
  def verify_base64(b64, secrets, scope) when is_list(secrets) do
    with {:ok, binary} <- decode_b64(b64),
         {:ok, receipt, received_mac} <- split(binary),
         :ok <- verify_mac(receipt, received_mac, secrets, scope),
         :ok <- check_expiry(receipt) do
      {:ok, receipt}
    end
  end

  # ── private ─────────────────────────────────────────────────────────────────

  defp encode_body(%__MODULE__{
         version: version,
         difficulty: difficulty,
         k: k,
         issued_at: issued_at,
         expires_at: expires_at,
         token_nonce: token_nonce
       }) do
    <<version::8, difficulty::32, k::32, issued_at::64, expires_at::64, token_nonce::64>>
  end

  # Prepending scope to the HMAC data provides domain separation: a receipt
  # signed for scope "bot" is cryptographically distinct from one for "abuse".
  # When scope is "" (default) this reduces to HMAC(secret, body), preserving
  # backward compatibility with receipts issued before scopes were introduced.
  defp compute_mac(secret, body, scope) do
    full = :crypto.mac(:hmac, :sha256, secret, scope <> body)
    binary_part(full, 0, @mac_size)
  end

  defp decode_b64(b64) do
    case Base.decode64(b64) do
      {:ok, bin} -> {:ok, bin}
      :error -> {:error, :invalid_receipt}
    end
  end

  defp split(binary) when byte_size(binary) == @total_size do
    <<body::binary-size(33), mac::binary-size(16)>> = binary

    case decode_body(body) do
      {:ok, receipt} -> {:ok, receipt, mac}
      {:error, _} -> {:error, :invalid_receipt}
    end
  end

  defp split(_), do: {:error, :invalid_receipt}

  defp decode_body(
         <<version::8, difficulty::32, k::32, issued_at::64, expires_at::64, token_nonce::64>>
       ) do
    {:ok,
     %__MODULE__{
       version: version,
       difficulty: difficulty,
       k: k,
       issued_at: issued_at,
       expires_at: expires_at,
       token_nonce: token_nonce
     }}
  end

  defp decode_body(_), do: {:error, :invalid_receipt}

  defp verify_mac(receipt, received_mac, secrets, scope) do
    body = encode_body(receipt)
    expected_macs = Enum.map(secrets, &compute_mac(&1, body, scope))

    if Enum.any?(expected_macs, fn expected ->
         byte_size(expected) == byte_size(received_mac) and
           :crypto.hash_equals(expected, received_mac)
       end) do
      :ok
    else
      {:error, :bad_mac}
    end
  end

  defp check_expiry(%__MODULE__{expires_at: expires_at}) do
    if System.os_time(:second) <= expires_at do
      :ok
    else
      {:error, :expired}
    end
  end
end
