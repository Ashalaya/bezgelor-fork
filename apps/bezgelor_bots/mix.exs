defmodule BezgelorBots.MixProject do
  use Mix.Project

  def project do
    [
      app: :bezgelor_bots,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: [
        # Create and migrate this checkout's test database first.
        test: [
          "ecto.create -r BezgelorDb.Repo --quiet",
          "ecto.migrate -r BezgelorDb.Repo --quiet",
          "test"
        ]
      ]
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {BezgelorBots.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:bandit, "~> 1.5"},
      {:plug, "~> 1.16"},
      {:websock_adapter, "~> 0.5"},
      {:jason, "~> 1.4"},
      {:telemetry, "~> 1.0"},
      {:bezgelor_core, in_umbrella: true},
      {:bezgelor_data, in_umbrella: true},
      {:bezgelor_db, in_umbrella: true},
      {:bezgelor_protocol, in_umbrella: true},
      {:bezgelor_world, in_umbrella: true}
    ]
  end
end
