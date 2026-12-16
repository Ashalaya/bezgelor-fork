defmodule BezgelorWorld.Scripts.ExplorerSurfaceDoorsTest do
  @moduledoc """
  Player report on Deradune's Deadwind Hollow: the cracked stone floor cannot be opened by an Explorer.

  The floor is "Unstable Ground", Creature2 23717 ("Explorer M897 Micro Door 4"), a Door unit (CreationTypeEnum 4)
  captured as an object spawn of entity type 4 on map prop 1071564, 1.6 m from where the player stood. The client's
  PathExplorerDoorEntrance row 40 names it the surface entrance, of door type 2, of PathExplorerDoor 21 (the Lost
  Caverns, mission 897 "EXPLORATION: The Lost Caverns"). The client offers an Explorer the ExplorerDoor click on a
  type 2 entrance only while the unit stands shut (WildStar64.exe 0x140722830), so the Explorer opens it. The zone
  loader skipped every door, so the client kept its own closed floor and there was nothing to click. The rule
  covers every type 2 entrance that is a Door unit: the four floors of the Lost Caverns.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Quest.MemoryStore

  @deadwind_floor 23_717
  @floor_at {-5381.337, -951.2437, -1453.31}
  @floor_prop 1_071_564
  # Where the reporter stood.
  @beside {-5380.6, -951.1, -1451.8}
  @explorer 3
  @soldier 0

  setup do
    id = 72_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    scripts =
      for unit <- surface_doors(),
          {module, arg} <- BezgelorWorld.Script.Registry.lookup(:creature, unit),
          do: {:creature, [unit], module, arg}

    zone =
      start_zone(
        world_id: 22,
        instance_id: 802_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, id: id, zone: zone}
  end

  # The client's rule: the surface entrances of door type 2 whose unit is a Door (CreationTypeEnum 4).
  defp surface_doors do
    for row <- BezgelorData.Paths.rows(:explorer_door_entrance),
        row.pathExplorerDoorTypeEnumSurface == 2,
        {:ok, c} <- [BezgelorData.Store.get_creature_full(row.creature2IdSurface)],
        Map.get(c, :CreationTypeEnum) == 4,
        uniq: true,
        do: row.creature2IdSurface
  end

  defp open?(zone, unit), do: Instance.get_creature(zone, unit)[:door_open] == true

  defp floor_unit(zone) do
    assert [%{entity: %{guid: guid}} = unit] = creatures_of(zone, @deadwind_floor, @floor_at, 1.0)
    {guid, unit}
  end

  test "the client's table names the four floors of the Lost Caverns" do
    assert Enum.sort(surface_doors()) == [23_263, 23_715, 23_716, 23_717]
  end

  test "the Deadwind Hollow floor stands shut on its prop", %{zone: zone} do
    {guid, unit} = floor_unit(zone)
    refute open?(zone, guid)
    create = ServerEntityCreate.from_creature(unit)
    assert create.entity_type == ServerEntityCreate.door_type()
    assert create.active_prop_id == @floor_prop
  end

  test "an Explorer's use opens the floor, and it shuts again", %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        health: 10_000,
        character: [active_path: @explorer, level: 7]
      )

    collect_packets(200)
    {floor, _} = floor_unit(zone)

    Instance.activate_unit(zone, guid, floor, :plain)
    assert eventually(fn -> open?(zone, floor) end, 5_000)

    [{module, _}] = BezgelorWorld.Script.Registry.lookup(:creature, @deadwind_floor)
    assert module.open_ms() == 60_000

    # Each floor has its own script instance: a timer made for an earlier use does nothing, the
    # timer of this floor's one use shuts it.
    name = module |> Module.split() |> List.last()
    ids = for %{name: ^name, id: id} <- script_list(zone), do: id
    assert length(ids) == 4

    for id <- ids, do: Instance.scripts(zone, {:trigger, id, :on_timer, [:close, 0]})
    Process.sleep(300)
    assert open?(zone, floor)

    for id <- ids, do: Instance.scripts(zone, {:trigger, id, :on_timer, [:close, 1]})
    assert eventually(fn -> not open?(zone, floor) end, 3_000)
  end

  test "another path's use leaves the floor shut", %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        health: 10_000,
        character: [active_path: @soldier, level: 7]
      )

    collect_packets(200)
    {floor, _} = floor_unit(zone)

    Instance.activate_unit(zone, guid, floor, :plain)
    Process.sleep(500)
    refute open?(zone, floor)
  end
end
