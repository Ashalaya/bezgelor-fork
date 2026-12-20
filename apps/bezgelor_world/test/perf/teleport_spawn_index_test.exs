defmodule BezgelorWorld.Perf.TeleportSpawnIndexTest do
  # async: false: call counting is global to the node.
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.TeleportShortcuts

  # The answer as it was worked out before: every world's spawns, then the designed ones.
  defp from_every_world do
    captured =
      for zone <- Store.get_all_spawn_zones(),
          s <- zone.creature_spawns,
          do: {s.creature_id, zone.world_id}

    designed =
      for {world_id, defs} <- DesignedSpawns.all(), d <- defs, do: {d.creature_id, world_id}

    (captured ++ designed)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, worlds} -> {id, Enum.uniq(worlds)} end)
  end

  test "every spawned creature is found in the same worlds, in the same order" do
    old = from_every_world()
    assert map_size(old) > 5_000

    assert TeleportShortcuts.spawn_worlds(Map.keys(old)) == old

    for id <- old |> Map.keys() |> Enum.take_every(97) do
      assert TeleportShortcuts.spawn_worlds([id]) == %{id => old[id]}
    end

    assert TeleportShortcuts.spawn_worlds([999_999_999]) == %{}
  end

  # The first lookup builds the spawn index once, aside; after that a lookup reads no world's
  # spawns, so the caller never copies a world's spawn list.
  test "looking for a creature reads no world's spawns once the index is built" do
    zone = Enum.find(Store.get_all_spawn_zones(), &(&1.creature_spawns != []))
    id = hd(zone.creature_spawns).creature_id

    TeleportShortcuts.spawn_worlds([id])

    mfas = [{Store, :get_all_spawn_zones, 0}, {Store, :get_creature_spawns, 1}]
    Enum.each(mfas, &:erlang.trace_pattern(&1, true, [:call_count]))
    TeleportShortcuts.spawn_worlds([id])

    [all, one] =
      Enum.map(mfas, fn mfa ->
        {:call_count, n} = :erlang.trace_info(mfa, :call_count)
        :erlang.trace_pattern(mfa, false, [:call_count])
        n
      end)

    assert all == 0
    assert one == 0
  end
end
