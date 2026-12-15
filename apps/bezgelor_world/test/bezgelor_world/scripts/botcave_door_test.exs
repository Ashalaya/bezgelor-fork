defmodule BezgelorWorld.Scripts.BotcaveDoorTest do
  @moduledoc """
  GitHub #1880 (player report 2482): in The Dominion Did It (5045) the Botcave door, the way to Equalizer Zyrio
  (19873), cannot be opened. The captured door (20359, entity type 4 on map prop 968395) was never spawned, so its
  two Door Control Panels (20365, 20366, "Opening Botcave Door") had nothing to open
  (`BezgelorWorld.Scripts.BotcaveDoor`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.BotcaveDoor

  @door 20_359
  @inner_panel 20_365
  @outer_panel 20_366
  @door_at {5454.58, -1020.981, -495.3102}
  @inner_at {5465.881, -1016.224, -498.8352}
  @outer_at {5453.41, -1013.85, -507.1362}

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 870_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, BotcaveDoor, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  defp open?(zone, door), do: Instance.get_creature(zone, door)[:door_open] == true

  test "the door stands shut on its map prop; the outer panel opens it, and it closes again", %{
    id: id,
    zone: zone
  } do
    {x, y, z} = @outer_at
    guid = enter(zone, connection(), id: id, position: {x + 1.0, y, z}, health: 100_000)
    collect_packets(200)

    assert [%{entity: %{guid: panel}}] = creatures_of(zone, @outer_panel, @outer_at, 0.1)
    assert [%{entity: %{guid: door}} = unit] = creatures_of(zone, @door, @door_at, 3.0)
    assert unit.spawn_def[:active_prop_id] == 968_395
    refute open?(zone, door)

    Instance.activate_unit(zone, guid, panel)
    assert eventually(fn -> open?(zone, door) end, 5_000)

    trigger(zone, "BotcaveDoor", :on_timer, [:close, 1])
    assert eventually(fn -> not open?(zone, door) end, 3_000)
  end

  test "the panel on Zyrio's side opens the door too", %{id: id, zone: zone} do
    {x, y, z} = @inner_at
    guid = enter(zone, connection(), id: id, position: {x + 1.0, y, z}, health: 100_000)
    collect_packets(200)

    assert [%{entity: %{guid: panel}}] = creatures_of(zone, @inner_panel, @inner_at, 0.1)
    assert [%{entity: %{guid: door}}] = creatures_of(zone, @door, @door_at, 3.0)

    Instance.activate_unit(zone, guid, panel)
    assert eventually(fn -> open?(zone, door) end, 5_000)
  end

  test "the script is bound to Whitevale's world, with the designed time" do
    assert {BotcaveDoor, nil} in BezgelorWorld.Script.Registry.lookup(:map, 51)
    assert BotcaveDoor.open_ms() == 60_000
  end
end
