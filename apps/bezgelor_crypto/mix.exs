defmodule BezgelorCrypto.MixProject do
  use Mix.Project

  def project do
    [
      app: :bezgelor_crypto,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps()
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger, :crypto]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      # Secure comparison for password verification
      {:plug_crypto, "~> 2.0"},
      # RFC 6238 TOTP codes for the second factor (BezgelorCrypto.Totp)
      {:nimble_totp, "~> 1.0"},
      {:stream_data, "~> 1.0", only: [:test, :dev]}
    ]
  end
end
