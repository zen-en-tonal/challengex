defmodule Challengex.ChallengePagePlug do
  @moduledoc """
  A Plug middleware that serves a browser-friendly interstitial page for
  Proof-of-Work challenges.

  Uses the same receipt/challenge verification flow as `Challengex.Plug`, but
  when a request needs proof-of-work it returns a `200 text/html` interstitial
  page instead of a bare `401`. The solver script is injected automatically
  before `</body>` and reloads the original page once work is complete.

  ## When to use

  This plug is best suited to HTML `GET` page loads. For APIs, XHR clients, or
  custom browser integrations, keep using `Challengex.Plug`.

  ## Options

  Accepts every option that `Challengex.Plug` accepts (including `:otp_app` and
  `:scope`), plus:

    * `:renderer` — `{module, function_name}` tuple or 1-arity function that
      renders the challenge page. Defaults to
      `{Challengex.ChallengePageHTML, :challenge_page}`.

    * `:title` — `<title>` text for the default renderer
      (default: `"Verifying your browser"`).

    * `:heading` — main heading for the default renderer
      (default: `"Checking your browser before accessing this page."`).

    * `:message` — body text for the default renderer
      (default: `"This page is protected by a proof-of-work challenge. Your browser will continue automatically."`).

    * `:styles` — extra CSS appended to the default renderer's stylesheet
      (default: `""`).

  ## Custom renderer

  A custom renderer is any `{module, function}` pair or 1-arity function that
  accepts an assigns map and returns rendered HTML (a `Phoenix.HTML.Safe`
  value, an `{:safe, iodata}` tuple, or a plain binary).

  The solver script is **always** injected automatically before `</body>`;
  the renderer does not need to include it.

  Assigns passed to the renderer:

    * `:conn`           — current `Plug.Conn`
    * `:challenge_b64`  — Base64-encoded challenge
    * `:title`          — title string
    * `:heading`        — heading string
    * `:message`        — message string
    * `:default_styles` — built-in CSS from `Challengex.ChallengePageHTML`
    * `:styles`         — extra CSS from `:styles` option

  Optional DOM hooks recognised by the solver script:

    * `data-challengex-status`  — primary status line
    * `data-challengex-detail`  — secondary detail line
    * `data-challengex-retry`   — button shown on failure

  ## Example

      plug Challengex.ChallengePagePlug,
        secret: "my_hmac_secret",
        difficulty: 20,
        k: 1,
        ttl: 60,
        receipt_ttl: 300

      # Custom renderer
      plug Challengex.ChallengePagePlug,
        secret: "my_hmac_secret",
        renderer: {MyAppWeb.PowChallengeHTML, :page}

      # Runtime configuration via application config
      # In config/runtime.exs:
      #   config :my_app, Challengex.ChallengePagePlug, secret: System.fetch_env!("POW_SECRET")
      plug Challengex.ChallengePagePlug, otp_app: :my_app
  """

  @behaviour Plug

  alias Challengex.Gate
  alias Challengex.ChallengePageHTML

  @solver_js_path Path.join(__DIR__, "../../priv/static/challengex/solver.js")
  @external_resource @solver_js_path
  @solver_js File.read!(@solver_js_path)

  @default_renderer {ChallengePageHTML, :challenge_page}
  @default_title "Verifying your browser"
  @default_heading "Checking your browser before accessing this page."
  @default_message "This page is protected by a proof-of-work challenge. Your browser will continue automatically."

  @impl Plug
  def init(opts) do
    case Keyword.pop(opts, :otp_app) do
      {nil, opts} -> build_config(opts)
      {otp_app, remaining_opts} -> {:otp_app, otp_app, remaining_opts}
    end
  end

  @impl Plug
  def call(conn, {:otp_app, otp_app, static_opts}) do
    app_opts = Application.get_env(otp_app, __MODULE__, [])
    config = build_config(Keyword.merge(app_opts, static_opts))
    do_call(conn, config)
  end

  def call(conn, config) do
    do_call(conn, config)
  end

  defp build_config(opts) do
    gate_config = Gate.init(opts)

    renderer =
      case Keyword.get(opts, :renderer, @default_renderer) do
        {mod, fun} when is_atom(mod) and is_atom(fun) ->
          {mod, fun}

        fun when is_function(fun, 1) ->
          fun

        _ ->
          raise ArgumentError,
                ":renderer must be a {module, function_name} tuple or a 1-arity function"
      end

    Map.merge(gate_config, %{
      renderer: renderer,
      title: Keyword.get(opts, :title, @default_title),
      heading: Keyword.get(opts, :heading, @default_heading),
      message: Keyword.get(opts, :message, @default_message),
      styles: Keyword.get(opts, :styles, "")
    })
  end

  defp do_call(conn, config) do
    case Gate.call(conn, config) do
      {:ok, conn} ->
        conn

      {:challenge, conn, challenge_b64} ->
        html =
          conn
          |> build_assigns(challenge_b64, config)
          |> render_page(config.renderer)
          |> inject_solver(challenge_b64)

        conn
        |> Plug.Conn.put_resp_header("x-challenge", challenge_b64)
        |> Plug.Conn.put_resp_content_type("text/html")
        |> Plug.Conn.send_resp(200, html)
        |> Plug.Conn.halt()
    end
  end

  # ── private ───────────────────────────────────────────────────────────────

  defp build_assigns(conn, challenge_b64, config) do
    %{
      conn: conn,
      challenge_b64: challenge_b64,
      title: config.title,
      heading: config.heading,
      message: config.message,
      default_styles: ChallengePageHTML.default_styles(),
      styles: config.styles
    }
  end

  defp render_page(assigns, {mod, fun}), do: rendered_to_string(apply(mod, fun, [assigns]))
  defp render_page(assigns, fun) when is_function(fun, 1), do: rendered_to_string(fun.(assigns))

  defp rendered_to_string(value) when is_binary(value), do: value
  defp rendered_to_string({:safe, iodata}), do: IO.iodata_to_binary(iodata)

  defp rendered_to_string(value) do
    value
    |> Phoenix.HTML.Safe.to_iodata()
    |> IO.iodata_to_binary()
  end

  # Injects window.__challengex config + the solver script before </body>.
  # Base64 characters ([A-Za-z0-9+/=]) are safe to embed unescaped in a JS
  # string literal delimited by double quotes.
  defp inject_solver(html, challenge_b64) do
    script = ~s(<script>\nwindow.__challengex={"challenge":"#{challenge_b64}"};\n#{@solver_js}\n</script>)
    String.replace(html, "</body>", "#{script}\n</body>", global: false)
  end
end
