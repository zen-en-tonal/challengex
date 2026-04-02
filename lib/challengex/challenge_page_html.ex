defmodule Challengex.ChallengePageHTML do
  @moduledoc """
  Default HTML renderer for `Challengex.ChallengePagePlug`.

  Renders a minimal, self-contained interstitial page using a HEEx template.
  The solver script is **not** part of this template; it is injected by the plug
  before `</body>` automatically.

  ## Assigns

    * `@conn` — current `Plug.Conn`
    * `@challenge_b64` — Base64-encoded challenge (available for custom renderers)
    * `@title` — `<title>` text
    * `@heading` — main `<h1>` text
    * `@message` — supporting paragraph text
    * `@default_styles` — built-in CSS (include in a custom `<style>` tag if desired)
    * `@styles` — extra CSS appended after `@default_styles`

  ## Optional DOM hooks (recognised by the solver script)

    * `data-challengex-status` — updated with the current solver status
    * `data-challengex-detail` — updated with a detail message
    * `data-challengex-retry` — shown (unhidden) if verification fails
  """

  use Phoenix.Component

  @default_styles """
  *, *::before, *::after { box-sizing: border-box; }
  body {
    margin: 0;
    font-family: system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
    background: #f8f9fa;
    color: #212529;
  }
  main {
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    min-height: 100vh;
    padding: 2rem;
    text-align: center;
  }
  h1 { font-size: 1.5rem; font-weight: 600; margin: 0 0 1rem; }
  p  { color: #6c757d; margin: 0.25rem 0; font-size: 0.95rem; }
  button {
    margin-top: 1.25rem;
    padding: 0.5rem 1.5rem;
    border: 1px solid #dee2e6;
    border-radius: 0.375rem;
    background: #fff;
    cursor: pointer;
    font-size: 0.9rem;
  }
  button:hover { background: #e9ecef; }
  """

  @doc """
  Returns the built-in CSS string so custom renderers can reuse it via `@default_styles`.
  """
  def default_styles, do: @default_styles

  @doc """
  Renders the default challenge interstitial page.
  """
  attr :conn,           :any,    required: true
  attr :challenge_b64,  :string, required: true
  attr :title,          :string, default: "Verifying your browser"
  attr :heading,        :string, default: "Checking your browser before continuing."
  attr :message,        :string, default: "This page is protected by a proof-of-work challenge. Your browser will continue automatically."
  attr :default_styles, :string, default: @default_styles
  attr :styles,         :string, default: ""

  def challenge_page(assigns) do
    ~H"""
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <title><%= @title %></title>
        <style>
          <%= Phoenix.HTML.raw(@default_styles) %>
          <%= Phoenix.HTML.raw(@styles) %>
        </style>
      </head>
      <body>
        <main>
          <h1><%= @heading %></h1>
          <p data-challengex-status>Preparing verification…</p>
          <p data-challengex-detail><%= @message %></p>
          <button data-challengex-retry hidden>Retry</button>
        </main>
      </body>
    </html>
    """
  end
end
