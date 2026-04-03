defmodule Challengex.ChallengePagePlugTest do
  use ExUnit.Case, async: true

  import Plug.Test
  import Bitwise, only: [bsl: 2]

  use Phoenix.Component

  alias Challengex.{Challenge, Puzzle, Receipt, SolutionSet}

  @secret "page_plug_test_secret"
  @opts Challengex.ChallengePagePlug.init(secret: @secret, difficulty: 1, k: 1, ttl: 60, receipt_ttl: 300)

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
    |> Challengex.ChallengePagePlug.call(opts)
  end

  # ── challenge page ────────────────────────────────────────────────────────

  test "no receipt or challenge → 200 HTML challenge page" do
    conn = conn(:get, "/") |> Challengex.ChallengePagePlug.call(@opts)
    assert conn.status == 200
    assert conn.halted
    [ct] = Plug.Conn.get_resp_header(conn, "content-type")
    assert ct =~ "text/html"
    assert conn.resp_body =~ "<!DOCTYPE html>"
  end

  test "challenge page contains heading" do
    conn = conn(:get, "/") |> Challengex.ChallengePagePlug.call(@opts)
    assert conn.resp_body =~ "Checking your browser"
  end

  test "challenge page injects solver script before </body>" do
    conn = conn(:get, "/") |> Challengex.ChallengePagePlug.call(@opts)
    body = conn.resp_body
    script_pos = :binary.match(body, "<script>") |> elem(0)
    body_close_pos = :binary.match(body, "</body>") |> elem(0)
    assert script_pos < body_close_pos
  end

  test "injected script sets window.__challengex with challenge" do
    conn = conn(:get, "/") |> Challengex.ChallengePagePlug.call(@opts)
    assert conn.resp_body =~ ~s(window.__challengex={"challenge":)
  end

  test "challenge embedded in script matches x-challenge header value" do
    # Get a challenge via Challengex.Plug to compare
    base_conn =
      conn(:get, "/")
      |> Challengex.ChallengePagePlug.call(@opts)

    [challenge_b64] = Plug.Conn.get_resp_header(base_conn, "x-challenge")
    assert base_conn.resp_body =~ ~s("challenge":"#{challenge_b64}")
  end

  test "challenge page emits x-challenge response header" do
    conn = conn(:get, "/") |> Challengex.ChallengePagePlug.call(@opts)
    assert [_] = Plug.Conn.get_resp_header(conn, "x-challenge")
  end

  # ── pass-through flows ────────────────────────────────────────────────────

  test "valid receipt header → passes through, does not render page" do
    receipt = Receipt.issue(1, 1, ttl: 300)
    receipt_b64 = Receipt.encode_base64(receipt, @secret)

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challengex-receipt", receipt_b64)
      |> Challengex.ChallengePagePlug.call(@opts)

    refute conn.halted
    assert %Receipt{} = conn.assigns.pow_receipt
  end

  test "valid challenge+solution → passes through, mints receipt" do
    conn = solve_and_call(@secret, @opts)
    refute conn.halted
    assert conn.status == nil
    assert [_] = Plug.Conn.get_resp_header(conn, "x-challengex-receipt")
    assert %Receipt{} = conn.assigns.pow_receipt
  end

  test "valid challenge+solution → receipt cookie is set" do
    conn = solve_and_call(@secret, @opts)
    assert conn.resp_cookies["pow_receipt"] != nil
  end

  test "valid receipt cookie → passes through" do
    receipt = Receipt.issue(1, 1, ttl: 300)
    receipt_b64 = Receipt.encode_base64(receipt, @secret)

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("cookie", "pow_receipt=#{receipt_b64}")
      |> Challengex.ChallengePagePlug.call(@opts)

    refute conn.halted
    assert %Receipt{} = conn.assigns.pow_receipt
  end

  test "expired receipt → serves challenge page" do
    receipt = Receipt.issue(1, 1, ttl: -1)
    receipt_b64 = Receipt.encode_base64(receipt, @secret)

    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challengex-receipt", receipt_b64)
      |> Challengex.ChallengePagePlug.call(@opts)

    assert conn.status == 200
    assert conn.halted
    assert conn.resp_body =~ "<!DOCTYPE html>"
  end

  # ── custom renderer ───────────────────────────────────────────────────────

  defmodule CustomRenderer do
    use Phoenix.Component

    def page(assigns) do
      ~H"""
      <!DOCTYPE html>
      <html>
        <head><title>Custom</title></head>
        <body>
          <p data-challengex-status>Custom challenge page</p>
          <p>challenge: <%= @challenge_b64 %></p>
        </body>
      </html>
      """
    end
  end

  test "custom {module, function} renderer is called" do
    opts = Challengex.ChallengePagePlug.init(
      secret: @secret,
      difficulty: 1,
      renderer: {CustomRenderer, :page}
    )

    conn = conn(:get, "/") |> Challengex.ChallengePagePlug.call(opts)
    assert conn.status == 200
    assert conn.resp_body =~ "Custom challenge page"
  end

  test "custom renderer receives challenge_b64 assign" do
    opts = Challengex.ChallengePagePlug.init(
      secret: @secret,
      difficulty: 1,
      renderer: {CustomRenderer, :page}
    )

    conn = conn(:get, "/") |> Challengex.ChallengePagePlug.call(opts)
    [challenge_b64] = Plug.Conn.get_resp_header(conn, "x-challenge")
    assert conn.resp_body =~ "challenge: #{challenge_b64}"
  end

  test "solver script is injected into custom renderer output" do
    opts = Challengex.ChallengePagePlug.init(
      secret: @secret,
      difficulty: 1,
      renderer: {CustomRenderer, :page}
    )

    conn = conn(:get, "/") |> Challengex.ChallengePagePlug.call(opts)
    assert conn.resp_body =~ "window.__challengex"
    refute conn.resp_body =~ "</body>\n</body>"
  end

  test "1-arity function renderer is accepted" do
    renderer = fn assigns ->
      {:safe, "<html><body><p>fn renderer #{assigns.challenge_b64}</p></body></html>"}
    end

    opts = Challengex.ChallengePagePlug.init(secret: @secret, difficulty: 1, renderer: renderer)
    conn = conn(:get, "/") |> Challengex.ChallengePagePlug.call(opts)
    assert conn.status == 200
    assert conn.resp_body =~ "fn renderer"
    assert conn.resp_body =~ "window.__challengex"
  end

  # ── init validation ───────────────────────────────────────────────────────

  test "init/1 raises for invalid renderer" do
    assert_raise ArgumentError, fn ->
      Challengex.ChallengePagePlug.init(secret: @secret, renderer: :bad)
    end
  end

  test "init/1 accepts custom title, heading, message, styles" do
    opts = Challengex.ChallengePagePlug.init(
      secret: @secret,
      title: "My Title",
      heading: "My Heading",
      message: "My Message",
      styles: "body { color: red; }"
    )

    assert opts.title == "My Title"
    assert opts.heading == "My Heading"
    assert opts.message == "My Message"
    assert opts.styles == "body { color: red; }"
  end

  test "default renderer uses title and heading options" do
    opts = Challengex.ChallengePagePlug.init(
      secret: @secret,
      difficulty: 1,
      title: "Wait a moment",
      heading: "One moment please"
    )

    conn = conn(:get, "/") |> Challengex.ChallengePagePlug.call(opts)
    assert conn.resp_body =~ "Wait a moment"
    assert conn.resp_body =~ "One moment please"
  end

  test "styles option injects extra CSS into page" do
    opts = Challengex.ChallengePagePlug.init(
      secret: @secret,
      difficulty: 1,
      styles: "body { background: hotpink; }"
    )

    conn = conn(:get, "/") |> Challengex.ChallengePagePlug.call(opts)
    assert conn.resp_body =~ "background: hotpink"
  end

  # ── otp_app runtime configuration ─────────────────────────────────────────

  test "init/1 with otp_app returns a lazy config tuple" do
    result = Challengex.ChallengePagePlug.init(otp_app: :challengex)
    assert {:otp_app, :challengex, []} = result
  end

  test "init/1 with otp_app preserves remaining opts in the tuple" do
    result = Challengex.ChallengePagePlug.init(otp_app: :challengex, difficulty: 1)
    assert {:otp_app, :challengex, [difficulty: 1]} = result
  end

  test "call/2 resolves config from application env when otp_app is set" do
    Application.put_env(:challengex, Challengex.ChallengePagePlug,
      secret: @secret, difficulty: 1, k: 1, ttl: 60, receipt_ttl: 300
    )

    on_exit(fn -> Application.delete_env(:challengex, Challengex.ChallengePagePlug) end)

    opts = Challengex.ChallengePagePlug.init(otp_app: :challengex)
    conn = conn(:get, "/") |> Challengex.ChallengePagePlug.call(opts)
    assert conn.status == 200
    assert conn.halted
    assert conn.resp_body =~ "<!DOCTYPE html>"
  end

  test "call/2 with otp_app: valid challenge+solution passes through" do
    Application.put_env(:challengex, Challengex.ChallengePagePlug,
      secret: @secret, difficulty: 1, k: 1, ttl: 60, receipt_ttl: 300
    )

    on_exit(fn -> Application.delete_env(:challengex, Challengex.ChallengePagePlug) end)

    opts = Challengex.ChallengePagePlug.init(otp_app: :challengex)
    conn = solve_and_call(@secret, opts)
    refute conn.halted
    assert [_] = Plug.Conn.get_resp_header(conn, "x-challengex-receipt")
  end

  test "call/2 with otp_app: inline opts override app config" do
    Application.put_env(:challengex, Challengex.ChallengePagePlug,
      secret: "other_secret", difficulty: 1
    )

    on_exit(fn -> Application.delete_env(:challengex, Challengex.ChallengePagePlug) end)

    opts = Challengex.ChallengePagePlug.init(otp_app: :challengex, secret: @secret)
    conn = solve_and_call(@secret, opts)
    refute conn.halted
  end
end
