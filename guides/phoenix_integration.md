# Challengex + Phoenix Integration Tutorial

This guide walks through integrating Challengex into a Phoenix application. You will learn how to:

1. Gate a Phoenix router pipeline with PoW
2. Serve the browser solver from `clients/js`
3. Build a LiveView that solves the challenge transparently
4. Apply dynamic difficulty per route
5. Read receipt metadata in controllers and LiveViews
6. Write ExUnit tests for the protected endpoints

---

## Prerequisites

- Phoenix ≥ 1.7
- Elixir ≥ 1.14
- `npm` (for building the browser solver)

---

## 1. Add the dependency

```elixir
# mix.exs
defp deps do
  [
    {:phoenix, "~> 1.7"},
    {:challengex, "~> 0.1.0"},
    # ...
  ]
end
```

```sh
mix deps.get
```

---

## 2. Configure secrets

Store your HMAC secret (or secrets for rotation) in `config/runtime.exs` so it stays out of source control:

```elixir
# config/runtime.exs
config :my_app, :challengex,
  secret: System.fetch_env!("CHALLENGEX_SECRET"),
  difficulty: 20,
  k: 1,
  ttl: 60,
  receipt_ttl: 300
```

For key rotation, supply a list:

```elixir
config :my_app, :challengex,
  secrets: [
    System.fetch_env!("CHALLENGEX_SECRET"),
    System.fetch_env!("CHALLENGEX_SECRET_OLD")
  ]
```

---

## 3. Gate a router pipeline

Create a helper module that reads runtime config and forwards it to `Challengex.Plug`:

```elixir
# lib/my_app_web/plugs/pow_gate.ex
defmodule MyAppWeb.Plugs.PowGate do
  @moduledoc "Wraps Challengex.Plug, reading options from application config."

  @behaviour Plug

  @impl Plug
  def init(_opts), do: []

  @impl Plug
  def call(conn, _opts) do
    cfg = Application.fetch_env!(:my_app, :challengex)

    opts =
      Challengex.Plug.init(
        Keyword.merge(
          [difficulty: 20, k: 1, ttl: 60, receipt_ttl: 300],
          cfg
        )
      )

    Challengex.Plug.call(conn, opts)
  end
end
```

Add the pipeline in your router:

```elixir
# lib/my_app_web/router.ex
defmodule MyAppWeb.Router do
  use MyAppWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {MyAppWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :pow_protected do
    plug MyAppWeb.Plugs.PowGate
  end

  # Unprotected routes (landing page, login, etc.)
  scope "/", MyAppWeb do
    pipe_through :browser

    get "/", PageController, :home
  end

  # Routes that require completed PoW
  scope "/app", MyAppWeb do
    pipe_through [:browser, :pow_protected]

    live "/dashboard", DashboardLive
    resources "/posts", PostController
  end
end
```

At this point, any request to `/app/*` that lacks a valid receipt header or cookie will receive `401 Unauthorized` with an `x-challenge` header containing a Base64-encoded puzzle.

---

## 4. Build and serve the browser solver

The `clients/js` package provides `fetchWithPow` and a synchronous `solveChallenge` helper. For Phoenix, bundle the solver into your existing asset pipeline.

### 4a. Install the client packages

From your Phoenix project's `assets/` directory:

```sh
cd assets
npm install /path/to/challengex/clients/shared /path/to/challengex/clients/js
```

Or, if the packages are published to npm:

```sh
cd assets
npm install @challengex/shared @challengex/client
```

### 4b. Wrap `window.fetch` with the PoW client

```js
// assets/js/app.js
import { ChallengeClient } from "@challengex/client";

// Module-level client keeps the receipt alive across navigations.
const powClient = new ChallengeClient();

// Intercept all fetch() calls so PoW challenges are handled automatically.
const _originalFetch = window.fetch.bind(window);
window.fetch = (input, init) => powClient.fetch(input, init);
```

Now every `fetch()` call in your JavaScript:

1. Attaches the cached receipt header on each request.
2. On a `401` with an `x-challenge` header, solves the puzzle and retries.
3. Captures the `x-challengex-receipt` response header for future requests.

The solved receipt is also stored in the `pow_receipt` cookie, so full-page navigations also pass the gate.

---

## 5. Handle PoW in LiveView

LiveView connections use a two-step handshake: an HTTP request (for the static mount) and a WebSocket upgrade. The PoW plug runs on the HTTP request. The receipt cookie minted there is sent automatically on the WebSocket upgrade, so no special handling is needed inside `mount/3`.

However, the first page load will hit the gate. The smoothest UX is a JavaScript hook that handles the initial challenge transparently:

```js
// assets/js/app.js
import { solveChallenge, encodeSolutionSetBase64 } from "@challengex/client";

// Before connecting LiveSocket, solve any pending PoW gate.
async function ensurePowCookie() {
  // Send a HEAD probe to a protected route.
  const res = await fetch("/app/dashboard", { method: "HEAD" });
  if (res.ok) return; // already have a receipt cookie

  const challengeB64 = res.headers.get("x-challenge");
  if (!challengeB64) return;

  // Solve the challenge and re-probe with the solution.
  const { solutionB64 } = await solveChallenge(challengeB64);
  await fetch("/app/dashboard", {
    method: "HEAD",
    headers: {
      "x-challenge": challengeB64,
      "x-solution": solutionB64,
    },
  });
  // The response sets the pow_receipt cookie; LiveSocket can now connect.
}

await ensurePowCookie();

// --- connect LiveSocket after PoW is satisfied ---
import { Socket } from "phoenix";
import { LiveSocket } from "phoenix_live_view";

const csrfToken = document
  .querySelector("meta[name='csrf-token']")
  ?.getAttribute("content");

const liveSocket = new LiveSocket("/live", Socket, {
  params: { _csrf_token: csrfToken },
});

liveSocket.connect();
window.liveSocket = liveSocket;
```

---

## 6. Read receipt metadata in controllers

After a request passes `Challengex.Plug`, `conn.assigns.pow_receipt` holds a `%Challengex.Receipt{}` struct. Your application can inspect it to apply its own access-control policy:

```elixir
defmodule MyAppWeb.PostController do
  use MyAppWeb, :controller

  # Require difficulty ≥ 20 to create a post (e.g., reject pre-cached easy receipts).
  def create(conn, params) do
    receipt = conn.assigns.pow_receipt

    if receipt.difficulty < 20 do
      conn
      |> put_status(:forbidden)
      |> json(%{error: "insufficient proof of work"})
    else
      post = MyApp.Posts.create!(params)
      render(conn, :show, post: post)
    end
  end
end
```

The `%Challengex.Receipt{}` fields:

| Field | Type | Description |
|---|---|---|
| `:difficulty` | integer | PoW difficulty that was satisfied |
| `:k` | integer | Number of solutions that were required |
| `:issued_at` | integer | Unix timestamp (seconds) |
| `:expires_at` | integer | Unix timestamp (seconds) |

You can also read the receipt inside a LiveView `mount/3`:

```elixir
defmodule MyAppWeb.DashboardLive do
  use MyAppWeb, :live_view

  def mount(_params, _session, socket) do
    receipt = socket.assigns[:pow_receipt]
    {:ok, assign(socket, difficulty_used: receipt && receipt.difficulty)}
  end
end
```

> **Note:** `conn.assigns` are not automatically forwarded to LiveView assigns. If you need
> receipt data inside a LiveView, copy it to the session in a plug before the LiveView mounts:
>
> ```elixir
> # lib/my_app_web/plugs/pow_gate.ex (call/2 — after Challengex.Plug.call/2)
> def call(conn, opts) do
>   conn = Challengex.Plug.call(conn, opts)
>   if receipt = conn.assigns[:pow_receipt] do
>     Plug.Conn.put_session(conn, :pow_receipt, receipt)
>   else
>     conn
>   end
> end
> ```
>
> Then read `socket.assigns.pow_receipt` or `get_session(conn, :pow_receipt)` as needed.

---

## 7. Apply dynamic difficulty per route

Implement `Challengex.Difficulty` to return a difficulty based on the request path, HTTP method, or any `Plug.Conn` field:

```elixir
# lib/my_app/pow_difficulty.ex
defmodule MyApp.PowDifficulty do
  @behaviour Challengex.Difficulty

  # Write operations on expensive endpoints get harder puzzles.
  @impl true
  def difficulty(%Plug.Conn{method: method, request_path: path})
      when method in ["POST", "PUT", "PATCH", "DELETE"] do
    case path do
      "/app/posts" -> 22
      "/app/comments" -> 20
      _ -> 18
    end
  end

  # Read requests are lighter.
  def difficulty(_conn), do: 14
end
```

Reference the module in config:

```elixir
# config/runtime.exs
config :my_app, :challengex,
  secret: System.fetch_env!("CHALLENGEX_SECRET"),
  difficulty: MyApp.PowDifficulty,
  k: 1,
  ttl: 60,
  receipt_ttl: 300
```

---

## 8. Key rotation in production

Supply an ordered list of secrets. Challengex always issues new tokens with the first secret and tries all secrets when verifying:

```elixir
# config/runtime.exs
config :my_app, :challengex,
  secrets: [
    System.fetch_env!("CHALLENGEX_SECRET_CURRENT"),
    System.fetch_env!("CHALLENGEX_SECRET_PREVIOUS")
  ],
  difficulty: 20,
  receipt_ttl: 300
```

To rotate:

1. Promote `CURRENT` → `PREVIOUS`.
2. Generate and deploy a new `CURRENT`.
3. Old receipts signed with `PREVIOUS` continue to verify until they expire.

---

## 9. Testing

### 9a. Test helpers

Add a `PowHelpers` module to `test/support/`:

```elixir
# test/support/pow_helpers.ex
defmodule MyAppWeb.PowHelpers do
  @moduledoc "Helpers for exercising the PoW gate in tests."

  alias Challengex.{Challenge, Receipt, SolutionSet, Verifier}

  @test_secret "test_secret"

  @doc "Returns Challengex.Plug options suitable for tests (difficulty=1, fast to solve)."
  def plug_opts(overrides \\ []) do
    Challengex.Plug.init(
      Keyword.merge(
        [secret: @test_secret, difficulty: 1, k: 1, ttl: 60, receipt_ttl: 300],
        overrides
      )
    )
  end

  @doc "Returns a valid Base64 receipt cookie value."
  def valid_receipt_b64(opts \\ []) do
    difficulty = Keyword.get(opts, :difficulty, 1)
    k = Keyword.get(opts, :k, 1)
    receipt = Receipt.issue(difficulty, k, ttl: 300)
    Receipt.encode_base64(receipt, @test_secret)
  end

  @doc "Issues and solves a challenge at difficulty=1. Returns `{challenge_b64, solution_b64}`."
  def solve_challenge do
    challenge_b64 = Challengex.issue_challenge(@test_secret, difficulty: 1, k: 1, ttl: 60)
    {:ok, challenge} = Challenge.decode_base64(challenge_b64)
    %{nonce: nonce, difficulty: d, k: k} = challenge.puzzle

    solutions =
      Enum.reduce_while(0..1_000_000, [], fn candidate, acc ->
        if Verifier.valid_solution?(nonce, candidate, d) do
          acc = [candidate | acc]
          if length(acc) == k, do: {:halt, Enum.reverse(acc)}, else: {:cont, acc}
        else
          {:cont, acc}
        end
      end)

    solution_b64 = solutions |> SolutionSet.new() |> SolutionSet.encode_base64()
    {challenge_b64, solution_b64}
  end
end
```

Import `PowHelpers` in `test/support/conn_case.ex`:

```elixir
defmodule MyAppWeb.ConnCase do
  use ExUnit.CaseTemplate

  using do
    quote do
      use MyAppWeb, :verified_routes
      import Plug.Conn
      import Phoenix.ConnTest
      import MyAppWeb.PowHelpers
      @endpoint MyAppWeb.Endpoint
    end
  end

  setup tags do
    # Use a low difficulty so tests finish in milliseconds.
    Application.put_env(:my_app, :challengex,
      secret: "test_secret",
      difficulty: 1,
      k: 1,
      ttl: 60,
      receipt_ttl: 300
    )

    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end
end
```

### 9b. Controller tests

```elixir
# test/my_app_web/controllers/post_controller_test.exs
defmodule MyAppWeb.PostControllerTest do
  use MyAppWeb.ConnCase

  describe "index — PoW gate" do
    test "returns 401 and x-challenge for a bare request", %{conn: conn} do
      conn = get(conn, ~p"/app/posts")
      assert conn.status == 401
      assert [_challenge] = get_resp_header(conn, "x-challenge")
    end

    test "passes when a valid receipt cookie is present", %{conn: conn} do
      receipt = valid_receipt_b64()

      conn =
        conn
        |> put_req_cookie("pow_receipt", receipt)
        |> get(~p"/app/posts")

      assert conn.status == 200
    end

    test "passes when solving inline with x-challenge + x-solution", %{conn: conn} do
      {challenge_b64, solution_b64} = solve_challenge()

      conn =
        conn
        |> put_req_header("x-challenge", challenge_b64)
        |> put_req_header("x-solution", solution_b64)
        |> get(~p"/app/posts")

      assert conn.status == 200
      assert [_receipt] = get_resp_header(conn, "x-challengex-receipt")
    end

    test "returns 401 for a tampered receipt", %{conn: conn} do
      conn =
        conn
        |> put_req_cookie("pow_receipt", "notavalidreceipt")
        |> get(~p"/app/posts")

      assert conn.status == 401
    end

    test "returns 401 for an expired receipt", %{conn: conn} do
      expired = Challengex.Receipt.issue(1, 1, ttl: -1)
      expired_b64 = Challengex.Receipt.encode_base64(expired, "test_secret")

      conn =
        conn
        |> put_req_header("x-challengex-receipt", expired_b64)
        |> get(~p"/app/posts")

      assert conn.status == 401
    end
  end
end
```

### 9c. Plug unit test (no Phoenix required)

```elixir
# test/my_app_web/plugs/pow_gate_test.exs
defmodule MyAppWeb.Plugs.PowGateTest do
  use ExUnit.Case, async: true

  alias Plug.Test
  alias Challengex.Receipt

  @secret "test_secret"
  @opts Challengex.Plug.init(
          secret: @secret,
          difficulty: 1,
          k: 1,
          ttl: 60,
          receipt_ttl: 60
        )

  test "bare request → 401 + x-challenge header" do
    conn = Test.conn(:get, "/") |> Challengex.Plug.call(@opts)
    assert conn.status == 401
    assert [_challenge] = Plug.Conn.get_resp_header(conn, "x-challenge")
  end

  test "valid receipt header → passes, assigns pow_receipt" do
    receipt_b64 =
      Receipt.issue(1, 1, ttl: 60) |> Receipt.encode_base64(@secret)

    conn =
      Test.conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challengex-receipt", receipt_b64)
      |> Challengex.Plug.call(@opts)

    refute conn.halted
    assert conn.assigns.pow_receipt.difficulty == 1
  end

  test "expired receipt → 401" do
    receipt_b64 =
      Receipt.issue(1, 1, ttl: -1) |> Receipt.encode_base64(@secret)

    conn =
      Test.conn(:get, "/")
      |> Plug.Conn.put_req_header("x-challengex-receipt", receipt_b64)
      |> Challengex.Plug.call(@opts)

    assert conn.status == 401
  end
end
```

---

## 10. Security notes

**Stateless replay window.** Receipts and challenges are valid within their TTL. For write-heavy routes, keep `ttl` and `receipt_ttl` short (30–60 s) and raise `difficulty` so replaying a solved challenge is expensive.

**Cookie flags.** In production, always set `cookie_secure: true`:

```elixir
plug Challengex.Plug,
  secret: ...,
  cookie_secure: true,
  cookie_same_site: "Strict"
```

**Choosing difficulty.** Difficulty 20 (≈ 1 million SHA-256 hashes) takes about 1 second in a modern browser. Adjust for your threat model:

| Difficulty | Approximate browser time | Use case |
|---|---|---|
| 14 | ~50 ms | Light bot deterrence |
| 18 | ~500 ms | Login / registration |
| 20 | ~1 s | API endpoints, writes |
| 22 | ~4 s | High-value actions |

**Do not use receipts as authentication.** `conn.assigns.pow_receipt` proves that computational work was done; it says nothing about *who* did it. Always pair Challengex with your existing authentication layer (Guardian, Pow, etc.).
