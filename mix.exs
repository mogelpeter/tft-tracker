defmodule TftTracker.MixProject do
  use Mix.Project

  def project do
    [
      app: :tft_tracker,
      version: "0.1.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: [test: "test --no-start"]
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {TftTracker.Application, []}
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:dotenvy, "~> 0.8.0"},
      {:jason, "~> 1.4"},
      {:redix, "~> 1.1"},
      {:req, "~> 0.6"},
      {:nostrum, "~> 0.9.1"},
      {:hammer, "~> 6.1"}
    ]
  end
end
