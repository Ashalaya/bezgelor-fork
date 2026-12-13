defmodule BezgelorWorld.Scripts.ExplorerHiddenPathsTest do
  @moduledoc """
  The Hidden Paths of the Northern Wilds: the Explorer vistas of "Direct Survivors to Camp" (35)
  and "Sniper Support" (36) stand on top of a pillar and a cliff that only the slabs an Explorer
  object reveals lead to; nothing placed them (`BezgelorWorld.Scripts.ExplorerHiddenPaths`).
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag :no_client_data
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.ExplorerHiddenPaths
  alias BezgelorWorld.Zone.Instance

  @rock {4450.8, -728.1, -5524.5}
  @vista {4469.87, -701.59, -5516.24}
  @slab 12_973
  @explorer 3
  @soldier 0

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 426,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, ExplorerHiddenPaths, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  defp rock(zone), do: creatures_of(zone, 12_946, @rock, 3.0)
  defp slabs(zone), do: creatures_of(zone, @slab, @rock, 60.0)

  test "the way climbs from the rock to the vista in steps a jump covers" do
    slabs = ExplorerHiddenPaths.slabs(@rock, @vista, 0)
    assert length(slabs) == 13
    {_, y, _} = List.last(slabs)
    assert_in_delta y, elem(@vista, 1) + ExplorerHiddenPaths.surface_offset(), 0.01

    [{_, a, _} | _] = slabs

    assert a - (elem(@rock, 1) + ExplorerHiddenPaths.surface_offset()) <=
             ExplorerHiddenPaths.max_rise()
  end

  @tag skip: @needs_client_data
  test "an Explorer who uses the Unusual Rock gets the way, which crumbles", %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @rock,
        character: [active_path: @explorer],
        health: 10_000
      )

    collect_packets(200)
    assert [%{entity: %{guid: unit}}] = rock(zone)
    assert slabs(zone) == []

    Instance.activate_unit(zone, guid, unit)
    assert eventually(fn -> length(slabs(zone)) == 13 end, 3_000)

    trigger(zone, "ExplorerHiddenPaths", :on_timer, [{:crumble, {guid, unit}}, 1])
    assert eventually(fn -> slabs(zone) == [] end, 3_000)
  end

  @tag skip: @needs_client_data
  test "a player of another path gets nothing", %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @rock,
        character: [active_path: @soldier],
        health: 10_000
      )

    collect_packets(200)
    assert [%{entity: %{guid: unit}}] = rock(zone)

    Instance.activate_unit(zone, guid, unit)
    Process.sleep(500)
    assert slabs(zone) == []
  end
end
