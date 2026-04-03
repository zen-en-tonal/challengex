defmodule Challengex.MixProject do
  use Mix.Project

  def project do
    [
      app: :challengex,
      version: "0.1.0",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      dialyzer: [plt_file: {:no_warn, "priv/plts/dialyzer.plt"}],
      deps: deps(),
      aliases: aliases()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:plug, "~> 1.0"},
      {:phoenix_html, "~> 4.2"},
      {:phoenix_live_view, "~> 1.0"},
      {:esbuild, "~> 0.9", runtime: Mix.env() == :dev},
      # for development and testing
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false}
    ]
  end

  defp aliases do
    [
      # Install npm deps then build both bundles
      "assets.setup": [
        "cmd wasm-pack build clients/wasm --target web --out-dir pkg --release",
        "cmd npm install --prefix clients"
      ],
      "assets.build": ["esbuild solver", "esbuild worker"],
      "assets.deploy": ["esbuild solver --minify", "esbuild worker --minify"]
    ]
  end
end
