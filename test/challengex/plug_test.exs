defmodule Challengex.PlugTest do
  use ExUnit.Case, async: true

  import Plug.Test
  import Bitwise, only: [bsl: 2]

  alias Challengex.{Challenge, Puzzle, Receipt, SolutionSet}

  @secret "plug_test_secret"
  @opts Challengex.Plug.init(secret: @secret, difficulty: 1, k: 1, ttl: 60, receipt_ttl: 300)

  defp solve(%Puzzle{difficulty: difficulty, nonce: nonce, k: k}) do
    threshold = bsl(1, 256 - difficulty)

    Stream.iterate(0, &(&1 + 1))
    |> Stream.filter(fn solution ->
      hash = :crypto.hash(:sha256, <<nonce::64, solution::64>>)
      :binary.decode_unsigned(hash, :big) < threshold
    end)
    |> Enum.take(k)
  end

  defp solve_and_call(secret, opts) do
    challenge = Challenge.issue(secret, difficulty: 1, k: 1, ttl: 60)
    solutions = solve(challenge.puzzle)
    c_b64 = Challenge.encode_base64(challenge)
    s_b64 = Base.encode64(SolutionSet.encode(SolutionSet.new(solutions)))

    conn(:get, "/")
    |> Plug.Conn.put_req_header("x-challenge", c_b64)
    |> Plug.Conn.put_req_header("x-solution", s_b64)
    |> Challengex.Plug.call(opts)
  end

  # ── challenge flow ────────────────────────────────────────────────────────────

  test "missing headers → 401 with x-challenge header" do
    conn = conn(:get, "/") |> Challengex.Plug.call(@opts)
    assert conn.status == 401
    assert [challenge_b64] = Plug.Conn.get_resp_header(conn, "x-challenge")
    assert {:ok, _} = Challenge.decode_base64(challenge_b64)
  end

  test "valid challenge+solution → passes through, mints receipt" do
    conn = solve_and_call(@secret, @opts)
    refute conn.halted
    assert conn.status == nil
    assert [receipt_b64] = Plug.Conn.get_resp_header(conn, "x-challengex-receipt")
    assert {:ok, _} = Receipt.verify_base64(receipt_b64, [@secret])
    assert %Receipt{} = conn.assigns.pow_receipt
  end

  test "valid challenge+solution → receipt carries correct difficulty and k" do
    conn = solve_and_call(@secret, @opts)
    receipt = conn.assigns.pow_receipt
    assert receipt.difficulty == 1
    assert receipt.k == 1
  end

  test "wrong solution → 401 with fresh x-challenge" do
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

  # ── receipt flow ──────────────────────────────────────────────────────────────

  test "valid receipt → passes through without re-challenging" do
    receipt = Receipt.issue(1, 1, ttl: 300)
    receipt_b64 = Receipt.encode_base64(receipt, @secret)

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challengex-receipt", receipt_b64)
      |> Challengex.Plug.call(@opts)

    refute conn.halted
    assert %Receipt{} = conn.assigns.pow_receipt
  end

  test "valid receipt → assigns pow_receipt with correct fields" do
    receipt = Receipt.issue(20, 3, ttl: 300)
    receipt_b64 = Receipt.encode_base64(receipt, @secret)

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challengex-receipt", receipt_b64)
      |> Challengex.Plug.call(@opts)

    assigned = conn.assigns.pow_receipt
    assert assigned.difficulty == 20
    assert assigned.k == 3
  end

  test "expired receipt → issues a fresh challenge" do
    receipt = Receipt.issue(1, 1, ttl: -1)
    receipt_b64 = Receipt.encode_base64(receipt, @secret)

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challengex-receipt", receipt_b64)
      |> Challengex.Plug.call(@opts)

    assert conn.status == 401
    assert [_] = Plug.Conn.get_resp_header(conn, "x-challenge")
  end

  test "tampered receipt → issues a fresh challenge" do
    receipt = Receipt.issue(1, 1, ttl: 300)
    <<_::8, rest::binary>> = Receipt.encode(receipt, @secret)
    tampered = Base.encode64(<<0xFF, rest::binary>>)

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challengex-receipt", tampered)
      |> Challengex.Plug.call(@opts)

    assert conn.status == 401
  end

  test "receipt takes priority over challenge headers when both present" do
    receipt = Receipt.issue(1, 1, ttl: 300)
    receipt_b64 = Receipt.encode_base64(receipt, @secret)

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challengex-receipt", receipt_b64)
      |> Plug.Conn.put_req_header("x-challenge", "garbage")
      |> Plug.Conn.put_req_header("x-solution", "garbage")
      |> Challengex.Plug.call(@opts)

    refute conn.halted
    assert %Receipt{} = conn.assigns.pow_receipt
  end

  # ── init ─────────────────────────────────────────────────────────────────────

  test "init/1 raises for missing secret" do
    assert_raise ArgumentError, fn ->
      Challengex.Plug.init(difficulty: 20)
    end
  end

  test "init/1 accepts secrets list" do
    opts = Challengex.Plug.init(secrets: ["a", "b"], difficulty: 10)
    assert opts.secrets == ["a", "b"]
  end

  test "init/1 stores receipt_ttl" do
    opts = Challengex.Plug.init(secret: "s", receipt_ttl: 120)
    assert opts.receipt_ttl == 120
  end
end
