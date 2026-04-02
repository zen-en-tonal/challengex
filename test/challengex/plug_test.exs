defmodule Challengex.PlugTest do
  use ExUnit.Case, async: true

  import Plug.Test

  import Bitwise, only: [bsl: 2]

  alias Challengex.{Challenge, Puzzle, SolutionSet}

  @secret "plug_test_secret"
  @opts Challengex.Plug.init(secret: @secret, difficulty: 1, k: 1, ttl: 60)

  defp solve(%Puzzle{difficulty: difficulty, nonce: nonce, k: k}) do
    threshold = bsl(1, 256 - difficulty)

    Stream.iterate(0, &(&1 + 1))
    |> Stream.filter(fn solution ->
      hash = :crypto.hash(:sha256, <<nonce::64, solution::64>>)
      :binary.decode_unsigned(hash, :big) < threshold
    end)
    |> Enum.take(k)
  end

  test "missing headers → 401 with X-Challenge header" do
    conn = conn(:get, "/") |> Challengex.Plug.call(@opts)
    assert conn.status == 401
    assert [challenge_b64] = Plug.Conn.get_resp_header(conn, "x-challenge")
    assert {:ok, _} = Challenge.decode_base64(challenge_b64)
  end

  test "valid challenge+solution → passes through (200)" do
    challenge = Challenge.issue(@secret, difficulty: 1, k: 1, ttl: 60)
    solutions = solve(challenge.puzzle)
    c_b64 = Challenge.encode_base64(challenge)
    s_b64 = Base.encode64(SolutionSet.encode(SolutionSet.new(solutions)))

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challenge", c_b64)
      |> Plug.Conn.put_req_header("x-solution", s_b64)
      |> Challengex.Plug.call(@opts)

    refute conn.halted
    assert conn.status == nil
  end

  test "wrong solution → 401 with fresh X-Challenge" do
    challenge = Challenge.issue(@secret, difficulty: 1, k: 1, ttl: 60)
    c_b64 = Challenge.encode_base64(challenge)
    bad_s_b64 = Base.encode64(SolutionSet.encode(SolutionSet.new([])))

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challenge", c_b64)
      |> Plug.Conn.put_req_header("x-solution", bad_s_b64)
      |> Challengex.Plug.call(@opts)

    assert conn.status == 401
    assert [_] = Plug.Conn.get_resp_header(conn, "x-challenge")
  end

  test "expired challenge → 401" do
    challenge = Challenge.issue(@secret, difficulty: 1, k: 1, ttl: -1)
    solutions = solve(challenge.puzzle)
    c_b64 = Challenge.encode_base64(challenge)
    s_b64 = Base.encode64(SolutionSet.encode(SolutionSet.new(solutions)))

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challenge", c_b64)
      |> Plug.Conn.put_req_header("x-solution", s_b64)
      |> Challengex.Plug.call(@opts)

    assert conn.status == 401
  end

  test "init/1 raises for missing secret" do
    assert_raise ArgumentError, fn ->
      Challengex.Plug.init(difficulty: 20)
    end
  end

  test "init/1 accepts secrets list" do
    opts = Challengex.Plug.init(secrets: ["a", "b"], difficulty: 10)
    assert opts.secrets == ["a", "b"]
  end
end
