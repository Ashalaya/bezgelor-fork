defmodule BezgelorDb.SetupAliasTest do
  @moduledoc """
  `mix ecto.setup` and `mix ecto.reset` from the umbrella root (scripts/setup.sh,
  scripts/reset-db.sh) run their steps in the root project, so the root must name a seed step that
  runs inside bezgelor_db: a bare `run priv/repo/seeds.exs` there names no file and starts every app.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  @app_dir Path.expand("../..", __DIR__)
  @root_mix Path.expand("../../../../mix.exs", __DIR__)

  # The root project's aliases, read from its mix.exs without loading it as a Mix project.
  defp root_aliases do
    {:ok, ast} = @root_mix |> File.read!() |> Code.string_to_quoted()

    {_, found} =
      Macro.prewalk(ast, nil, fn
        {:defp, _, [{:aliases, _, _}, [do: body]]} = node, nil -> {node, body}
        node, acc -> {node, acc}
      end)

    assert found, "the root mix.exs defines no aliases/0"
    {aliases, _} = Code.eval_quoted(found)
    aliases
  end

  test "the root ecto.setup seeds inside bezgelor_db, and the seeds file is there" do
    steps = Keyword.get(root_aliases(), :"ecto.setup")
    assert steps, "the root mix.exs has no ecto.setup alias"

    assert "cmd --app bezgelor_db mix run priv/repo/seeds.exs" in steps
    assert File.regular?(Path.join(@app_dir, "priv/repo/seeds.exs"))
    refute Enum.any?(steps, &String.starts_with?(&1, "run ")), inspect(steps)
  end

  test "the root ecto.reset ends in the root ecto.setup" do
    assert Keyword.get(root_aliases(), :"ecto.reset") == ["ecto.drop", "ecto.setup"]
  end
end
