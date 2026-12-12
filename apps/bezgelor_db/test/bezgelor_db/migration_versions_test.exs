defmodule BezgelorDb.MigrationVersionsTest do
  # Ecto refuses to migrate at all when two files carry the same version, so two branches that each pick
  # the same one only fail once they meet. No database is needed to see it.
  use ExUnit.Case, async: true

  test "no two migrations share a version" do
    files = Path.wildcard(Path.expand("../../priv/repo/migrations/*.exs", __DIR__))
    assert files != []

    clashes =
      files
      |> Enum.map(&Path.basename/1)
      |> Enum.group_by(&(&1 |> String.split("_", parts: 2) |> hd()))
      |> Enum.filter(fn {_version, names} -> length(names) > 1 end)

    assert clashes == []
  end
end
