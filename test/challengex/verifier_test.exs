defmodule Challengex.VerifierTest do
  use ExUnit.Case, async: true

  import Bitwise, only: [bsl: 2]

  alias Challengex.{Challenge, Puzzle, SolutionSet, Verifier}

  @secret "test_secret"

  # Solve puzzle by brute-force (low difficulty for speed)
  defp solve(%Puzzle{difficulty: difficulty, nonce: nonce, k: k}) do
    threshold = bsl(1, 256 - difficulty)

    Stream.iterate(0, &(&1 + 1))
    |> Stream.filter(fn solution ->
      hash = :crypto.hash(:sha256, <<nonce::64, solution::64>>)
      :binary.decode_unsigned(hash, :big) < threshold
    end)
    |> Enum.take(k)
  end

  defp make_valid_pair(opts \\ []) do
    opts = Keyword.merge([difficulty: 1, k: 1, ttl: 60], opts)
    challenge = Challenge.issue(@secret, opts)
    solutions = solve(challenge.puzzle)
    solution_set = SolutionSet.new(solutions)

    {Challenge.encode_base64(challenge), Base.encode64(SolutionSet.encode(solution_set))}
  end

  test "verify/3 returns :ok for valid challenge+solution" do
    {c_b64, s_b64} = make_valid_pair()
    assert :ok = Verifier.verify(c_b64, s_b64, [@secret])
  end

  test "verify/3 returns :ok with key rotation" do
    {c_b64, s_b64} = make_valid_pair()
    assert :ok = Verifier.verify(c_b64, s_b64, ["old_secret", @secret])
  end

  test "verify/3 returns {:error, :bad_mac} for wrong secret" do
    {c_b64, s_b64} = make_valid_pair()
    assert {:error, :bad_mac} = Verifier.verify(c_b64, s_b64, ["wrong"])
  end

  test "verify/3 returns {:error, :expired} for expired challenge" do
    challenge = Challenge.issue(@secret, difficulty: 1, k: 1, ttl: -1)
    solutions = solve(challenge.puzzle)
    s_b64 = Base.encode64(SolutionSet.encode(SolutionSet.new(solutions)))
    c_b64 = Challenge.encode_base64(challenge)
    assert {:error, :expired} = Verifier.verify(c_b64, s_b64, [@secret])
  end

  test "verify/3 returns {:error, :insufficient_solutions} with no valid solutions" do
    {_c_b64, _} = make_valid_pair()
    bad_solutions = Base.encode64(SolutionSet.encode(SolutionSet.new([0])))
    # difficulty=1 means ~50% chance of a random solution passing — use 0 which
    # is astronomically unlikely to be valid, but technically not guaranteed.
    # We override with difficulty: 20 to make failure certain.
    challenge = Challenge.issue(@secret, difficulty: 20, k: 1, ttl: 60)
    c20_b64 = Challenge.encode_base64(challenge)
    assert {:error, :insufficient_solutions} = Verifier.verify(c20_b64, bad_solutions, [@secret])
  end

  test "verify/3 deduplicates solutions" do
    challenge = Challenge.issue(@secret, difficulty: 1, k: 2, ttl: 60)
    [s1 | _] = solve(challenge.puzzle)
    # Duplicate the same solution — should NOT satisfy k=2
    dup_set = SolutionSet.new([s1, s1])
    c_b64 = Challenge.encode_base64(challenge)
    s_b64 = Base.encode64(SolutionSet.encode(dup_set))
    assert {:error, :insufficient_solutions} = Verifier.verify(c_b64, s_b64, [@secret])
  end

  test "verify/3 returns {:error, :invalid_challenge} for garbage challenge" do
    assert {:error, :invalid_challenge} =
             Verifier.verify("notbase64!!", Base.encode64(<<0::32>>), [@secret])
  end
end
