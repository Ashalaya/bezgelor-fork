defmodule BezgelorWorld.BuildTimeEnvTest do
  @moduledoc """
  A release evaluates config/config.exs when it is built, so a variable read only there does nothing
  on the running server, and says nothing about it. Every variable a server setting reads there must
  also be read in config/runtime.exs; no module may read one into an attribute at compile time.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../../..", __DIR__)

  # The development database's parts: a server is given DATABASE_URL, which runtime.exs reads.
  @development_only ~w(POSTGRES_DB POSTGRES_USER POSTGRES_PASSWORD POSTGRES_HOST POSTGRES_PORT)

  defp read_variables(file) do
    ~r/System\.(?:get_env|fetch_env!?)\(\s*"([A-Z0-9_]+)"/
    |> Regex.scan(File.read!(Path.join(@root, file)), capture: :all_but_first)
    |> List.flatten()
  end

  test "every variable config.exs reads is read again when the server starts" do
    runtime = File.read!(Path.join(@root, "config/runtime.exs"))

    missing =
      (read_variables("config/config.exs") -- @development_only)
      |> Enum.uniq()
      |> Enum.reject(&String.contains?(runtime, ~s("#{&1}")))

    assert missing == [], "read only when the release is built: #{inspect(missing)}"
  end

  test "no module attribute holds an environment variable read at compile time" do
    offenders =
      for file <- Path.wildcard(Path.join(@root, "apps/*/lib/**/*.ex")),
          line <- file |> File.read!() |> String.split("\n"),
          line =~ ~r/^\s*@(?!doc|moduledoc)\w+\s.*System\.(get_env|fetch_env)/,
          do: "#{Path.relative_to(file, @root)}: #{String.trim(line)}"

    assert offenders == []
  end
end
