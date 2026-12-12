defmodule BezgelorWorld.Perf.FactionWalkTest do
  # async: false: call counting is global to the node.
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Faction

  # Every pair of faction ids the tables name, and 0 (no faction).
  defp ids do
    factions = Store.list_factions2()
    rels = Store.list_faction_relationships()

    ([0] ++
       Enum.map(factions, & &1.id) ++
       Enum.map(factions, &Map.get(&1, :faction2IdParent, 0)) ++
       Enum.flat_map(rels, &[&1.factionId0, &1.factionId1]))
    |> Enum.uniq()
    |> Enum.sort()
  end

  # The answer as it was worked out before: "is `towards` under `related`" by searching
  # `related`'s children. The subtrees are collected once so that all pairs can be compared.
  defp searched_downwards do
    all = ids()
    below = Map.new(all, &{&1, subtree(&1)})
    parents = Map.new(Store.list_factions2(), &{&1.id, Map.get(&1, :faction2IdParent, 0)})

    rows =
      Map.new(
        all,
        &{&1, &1 |> Store.get_faction2_relationships() |> Enum.uniq_by(fn r -> r.factionId1 end)}
      )

    fn own, target ->
      case up(target, own, parents, rows, below) || up(own, target, parents, rows, below) do
        nil -> if own == target, do: :friendly, else: :neutral
        level -> Faction.level_disposition(level)
      end
    end
  end

  defp up(faction, towards, parents, rows, below) do
    case Map.fetch(parents, faction) do
      {:ok, parent} ->
        Enum.find_value(Map.get(rows, faction, []), fn rel ->
          related = rel.factionId1

          if related == towards or MapSet.member?(Map.get(below, related, MapSet.new()), towards),
            do: Map.get(rel, :factionLevel, 0)
        end) || up(parent, towards, parents, rows, below)

      :error ->
        nil
    end
  end

  defp subtree(id) do
    Enum.reduce(Store.get_faction2_children(id), MapSet.new(), fn child, acc ->
      acc |> MapSet.put(child.id) |> MapSet.union(subtree(child.id))
    end)
  end

  @tag timeout: 600_000
  test "every pair has the disposition the search of the subtrees gave" do
    old = searched_downwards()
    all = ids()
    assert length(all) > 1_000

    different =
      for own <- all,
          target <- all,
          Faction.disposition(own, target) != old.(own, target),
          do: {own, target}

    assert different == []
  end

  test "a disposition is found without listing any faction's children" do
    all = ids()
    mfa = {Store, :get_faction2_children, 1}
    :erlang.trace_pattern(mfa, true, [:call_count])

    {:reductions, before} = Process.info(self(), :reductions)
    for own <- all, do: Faction.disposition(own, 166)
    {:reductions, spent} = Process.info(self(), :reductions)

    {:call_count, calls} = :erlang.trace_info(mfa, :call_count)
    :erlang.trace_pattern(mfa, false, [:call_count])

    IO.puts(
      "disposition/2 towards 166 over #{length(all)} factions: #{calls} child lookups, #{div(spent - before, length(all))} reductions a call"
    )

    assert calls == 0
  end
end
