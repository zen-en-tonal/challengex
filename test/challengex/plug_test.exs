defmodule Challengex.PlugTest do
  use ExUnit.Case, async: true

  import Plug.Test
  import Bitwise, only: [bsl: 2]

  alias Challengex.{Challenge, Puzzle, Receipt, SolutionSet}

  defmodule RouteDifficulty do
    @behaviour Challengex.Difficulty

    @impl true
    def difficulty(%Plug.Conn{request_path: "/hard"}), do: 2
    def difficulty(_conn), do: 1
  end

  defmodule InvalidDifficulty do
    @behaviour Challengex.Difficulty

    @impl true
    def difficulty(_conn), do: 0
  end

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

  defp solve_dynamic_and_call(opts, path) do
    challenge_conn = conn(:get, path) |> Challengex.Plug.call(opts)
    [c_b64] = Plug.Conn.get_resp_header(challenge_conn, "x-challenge")
    {:ok, challenge} = Challenge.decode_base64(c_b64)
    s_b64 = Base.encode64(SolutionSet.encode(SolutionSet.new(solve(challenge.puzzle))))

    conn(:get, path)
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

  test "init/1 accepts difficulty module" do
    opts = Challengex.Plug.init(secret: "s", difficulty: RouteDifficulty)
    assert opts.difficulty == RouteDifficulty
  end

  test "init/1 raises for difficulty module without callback" do
    assert_raise ArgumentError, fn ->
      Challengex.Plug.init(secret: "s", difficulty: String)
    end
  end

  # ── otp_app runtime configuration ─────────────────────────────────────────

  test "init/1 with otp_app returns a lazy config tuple" do
    result = Challengex.Plug.init(otp_app: :challengex)
    assert {:otp_app, :challengex, []} = result
  end

  test "init/1 with otp_app preserves remaining opts in the tuple" do
    result = Challengex.Plug.init(otp_app: :challengex, difficulty: 1)
    assert {:otp_app, :challengex, [difficulty: 1]} = result
  end

  test "call/2 resolves config from application env when otp_app is set" do
    Application.put_env(:challengex, Challengex.Plug, secret: @secret, difficulty: 1, k: 1, ttl: 60, receipt_ttl: 300)

    on_exit(fn -> Application.delete_env(:challengex, Challengex.Plug) end)

    opts = Challengex.Plug.init(otp_app: :challengex)
    conn = conn(:get, "/") |> Challengex.Plug.call(opts)
    assert conn.status == 401
    assert [_] = Plug.Conn.get_resp_header(conn, "x-challenge")
  end

  test "call/2 with otp_app: valid challenge+solution passes through" do
    Application.put_env(:challengex, Challengex.Plug, secret: @secret, difficulty: 1, k: 1, ttl: 60, receipt_ttl: 300)

    on_exit(fn -> Application.delete_env(:challengex, Challengex.Plug) end)

    opts = Challengex.Plug.init(otp_app: :challengex)
    conn = solve_and_call(@secret, opts)
    refute conn.halted
    assert [receipt_b64] = Plug.Conn.get_resp_header(conn, "x-challengex-receipt")
    assert {:ok, _} = Receipt.verify_base64(receipt_b64, [@secret])
  end

  test "call/2 with otp_app: inline opts override app config" do
    Application.put_env(:challengex, Challengex.Plug, secret: "other_secret", difficulty: 1)

    on_exit(fn -> Application.delete_env(:challengex, Challengex.Plug) end)

    opts = Challengex.Plug.init(otp_app: :challengex, secret: @secret)
    conn = solve_and_call(@secret, opts)
    refute conn.halted
  end

  test "call/2 raises when otp_app config is missing secret" do
    Application.put_env(:challengex, Challengex.Plug, difficulty: 1)

    on_exit(fn -> Application.delete_env(:challengex, Challengex.Plug) end)

    opts = Challengex.Plug.init(otp_app: :challengex)

    assert_raise ArgumentError, fn ->
      conn(:get, "/") |> Challengex.Plug.call(opts)
    end
  end

  test "init/1 stores cookie options with defaults" do
    opts = Challengex.Plug.init(secret: "s")
    assert opts.cookie_name == "pow_receipt"
    assert opts.cookie_secure == false
    assert opts.cookie_http_only == true
    assert opts.cookie_same_site == "Lax"
  end

  test "init/1 accepts custom cookie options" do
    opts =
      Challengex.Plug.init(
        secret: "s",
        cookie_name: "my_receipt",
        cookie_secure: true,
        cookie_same_site: "Strict"
      )

    assert opts.cookie_name == "my_receipt"
    assert opts.cookie_secure == true
    assert opts.cookie_same_site == "Strict"
  end

  # ── cookie flow ───────────────────────────────────────────────────────────────

  test "valid challenge+solution → receipt is set in response cookie" do
    conn = solve_and_call(@secret, @opts)
    cookie = conn.resp_cookies["pow_receipt"]
    assert cookie != nil
    assert {:ok, _} = Receipt.verify_base64(cookie.value, [@secret])
  end

  test "valid challenge+solution → cookie has correct max_age" do
    conn = solve_and_call(@secret, @opts)
    assert conn.resp_cookies["pow_receipt"].max_age == 300
  end

  test "valid challenge+solution → cookie defaults: http_only=true, same_site=Lax" do
    conn = solve_and_call(@secret, @opts)
    cookie = conn.resp_cookies["pow_receipt"]
    assert cookie.http_only == true
    assert cookie.same_site == "Lax"
  end

  test "valid receipt in cookie → passes through" do
    receipt = Receipt.issue(1, 1, ttl: 300)
    receipt_b64 = Receipt.encode_base64(receipt, @secret)

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("cookie", "pow_receipt=#{receipt_b64}")
      |> Challengex.Plug.call(@opts)

    refute conn.halted
    assert %Receipt{} = conn.assigns.pow_receipt
  end

  test "expired receipt in cookie → issues a fresh challenge" do
    receipt = Receipt.issue(1, 1, ttl: -1)
    receipt_b64 = Receipt.encode_base64(receipt, @secret)

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("cookie", "pow_receipt=#{receipt_b64}")
      |> Challengex.Plug.call(@opts)

    assert conn.status == 401
  end

  test "header receipt takes priority over cookie receipt" do
    valid_receipt = Receipt.issue(1, 1, ttl: 300)
    valid_b64 = Receipt.encode_base64(valid_receipt, @secret)

    expired_receipt = Receipt.issue(1, 1, ttl: -1)
    expired_b64 = Receipt.encode_base64(expired_receipt, @secret)

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challengex-receipt", valid_b64)
      |> Plug.Conn.put_req_header("cookie", "pow_receipt=#{expired_b64}")
      |> Challengex.Plug.call(@opts)

    refute conn.halted
    assert %Receipt{} = conn.assigns.pow_receipt
  end

  test "custom cookie name is used" do
    opts = Challengex.Plug.init(secret: @secret, difficulty: 1, k: 1, cookie_name: "my_pow")
    conn = solve_and_call(@secret, opts)
    assert conn.resp_cookies["my_pow"] != nil
    assert conn.resp_cookies["pow_receipt"] == nil
  end

  # ── dynamic difficulty ────────────────────────────────────────────────────────

  test "dynamic difficulty module issues request-specific challenge difficulty" do
    opts = Challengex.Plug.init(secret: @secret, difficulty: RouteDifficulty, k: 1, ttl: 60)

    conn =
      conn(:get, "/hard")
      |> Challengex.Plug.call(opts)

    assert conn.status == 401
    assert [challenge_b64] = Plug.Conn.get_resp_header(conn, "x-challenge")
    assert {:ok, challenge} = Challenge.decode_base64(challenge_b64)
    assert challenge.puzzle.difficulty == 2
  end

  test "dynamic difficulty receipt reflects verified challenge difficulty" do
    opts = Challengex.Plug.init(secret: @secret, difficulty: RouteDifficulty, k: 1, ttl: 60)
    conn = solve_dynamic_and_call(opts, "/hard")

    refute conn.halted
    assert %Receipt{} = conn.assigns.pow_receipt
    assert conn.assigns.pow_receipt.difficulty == 2
  end

  test "dynamic difficulty module must return a valid difficulty" do
    opts = Challengex.Plug.init(secret: @secret, difficulty: InvalidDifficulty)

    assert_raise ArgumentError, fn ->
      conn(:get, "/")
      |> Challengex.Plug.call(opts)
    end
  end

  # ── scope ─────────────────────────────────────────────────────────────────────

  test "init/1 with scope derives cookie name automatically" do
    opts = Challengex.Plug.init(secret: "s", scope: "bot")
    assert opts.scope == "bot"
    assert opts.cookie_name == "pow_receipt_bot"
  end

  test "init/1 with scope allows explicit cookie_name override" do
    opts = Challengex.Plug.init(secret: "s", scope: "bot", cookie_name: "custom")
    assert opts.cookie_name == "custom"
  end

  test "receipt minted by scoped plug passes the same scoped plug" do
    opts = Challengex.Plug.init(secret: @secret, difficulty: 1, k: 1, scope: "bot")
    conn = solve_and_call(@secret, opts)
    refute conn.halted
    assert [receipt_b64] = Plug.Conn.get_resp_header(conn, "x-challengex-receipt")
    assert {:ok, _} = Receipt.verify_base64(receipt_b64, [@secret], "bot")
  end

  test "receipt from one scope is rejected by a plug with a different scope" do
    bot_opts = Challengex.Plug.init(secret: @secret, difficulty: 1, k: 1, scope: "bot")
    abuse_opts = Challengex.Plug.init(secret: @secret, difficulty: 1, k: 1, scope: "abuse")

    bot_conn = solve_and_call(@secret, bot_opts)
    [receipt_b64] = Plug.Conn.get_resp_header(bot_conn, "x-challengex-receipt")

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challengex-receipt", receipt_b64)
      |> Challengex.Plug.call(abuse_opts)

    assert conn.halted
    assert conn.status == 401
  end

  test "scoped plug uses its own cookie name" do
    opts = Challengex.Plug.init(secret: @secret, difficulty: 1, k: 1, scope: "bot")
    conn = solve_and_call(@secret, opts)
    assert conn.resp_cookies["pow_receipt_bot"] != nil
    assert conn.resp_cookies["pow_receipt"] == nil
  end
end
