defmodule Challengex.Verifier do
  @moduledoc """
  Verifies a PoW challenge/solution pair.

  Verification order (fail-fast):
    1. Decode challenge
    2. MAC verification
    3. Expiry check
    4. Decode solution set
    5. PoW validation — count unique valid solutions >= k
  """

  import Bitwise, only: [bsl: 2]

  alias Challengex.{Challenge, SolutionSet}

  @doc """
  Verifies a Base64-encoded challenge and solution set against the given secrets.

  Returns `:ok` or `{:error, reason}`.
  """
  @spec verify(challenge_b64 :: String.t(), solution_b64 :: String.t(), secrets :: [binary()]) ::
          :ok | {:error, atom()}
  def verify(challenge_b64, solution_b64, secrets) when is_list(secrets) do
    with {:ok, challenge} <- Challenge.decode_base64(challenge_b64),
         {:ok, challenge} <- Challenge.verify_mac(challenge, secrets),
         :ok <- check_expiry(challenge.puzzle),
         {:ok, solution_set} <- decode_solution_set(solution_b64),
         :ok <- check_pow(challenge.puzzle, solution_set) do
      :ok
    end
  end

  defp check_expiry(%{expires_at: expires_at}) do
    if System.os_time(:second) <= expires_at do
      :ok
    else
      {:error, :expired}
    end
  end

  defp decode_solution_set(b64) do
    case Base.decode64(b64) do
      {:ok, binary} -> SolutionSet.decode(binary)
      :error -> {:error, :invalid_solution_set}
    end
  end

  defp check_pow(%{difficulty: difficulty, k: k, nonce: nonce}, %{solutions: solutions}) do
    threshold = pow2(256 - difficulty)

    valid_count =
      solutions
      |> Enum.uniq()
      |> Enum.reduce_while(0, fn solution, count ->
        if hash_value(nonce, solution) < threshold do
          new_count = count + 1
          if new_count >= k, do: {:halt, new_count}, else: {:cont, new_count}
        else
          {:cont, count}
        end
      end)

    if valid_count >= k, do: :ok, else: {:error, :insufficient_solutions}
  end

  defp hash_value(nonce, solution) do
    digest = :crypto.hash(:sha256, <<nonce::64, solution::64>>)
    :binary.decode_unsigned(digest, :big)
  end

  # 2^n as an integer
  defp pow2(n), do: bsl(1, n)
end
