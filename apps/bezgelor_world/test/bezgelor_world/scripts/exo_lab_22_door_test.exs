defmodule BezgelorWorld.Scripts.ExoLab22DoorTest do
  @moduledoc """
  Issue 1550 (player reports 2046, 2432): on Crimson Isle (world 870, Scarhide Camp) the right code
  on Exo-Lab 22's keypad (Creature2 33408, "Door Control Panel - CSI": activate spell 36565, a
  ClientSideInteraction keypad, row 407, code 3734 - the code of the journal "Dead Men Tell No
  Tales") did not open the Dreg Room Door (33410, captured on map prop 1408750353303). The door
  was never spawned, so the client kept the map's own shut prop, and nothing opened it.

  The door is now spawned shut; a right code on the keypad opens it, and so does the panel on the
  inner side (33409, "Door Control Panel - No-CSI", activate spell 83162, no code).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @keypad 33_408
  @inner_panel 33_409
  @door 33_410
  @keypad_at {-7069.279, -1047.104, -977.3118}
  @inner_panel_at {-7068.988, -1045.907, -963.9085}
  @door_at {-7078.798, -1049.414, -970.695}
  @door_prop 1_408_750_353_303
  # The keypad's activate spell (Spell4 36565, a ClientSideInteraction keypad).
  @keypad_spell 36_565

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    # The scripts bound to Crimson Isle's world, as the zone loads them.
    scripts = for {module, args} <- Registry.lookup(:map, 870), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 870,
        instance_id: 870_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, id: id, zone: zone}
  end

  defp open?(zone, door), do: Instance.get_creature(zone, door)[:door_open] == true

  defp door(zone) do
    assert [%{entity: %{guid: door}} = unit] = creatures_of(zone, @door, @door_at, 3.0),
           "the Dreg Room Door is not spawned"

    assert unit.spawn_def[:active_prop_id] == @door_prop
    door
  end

  defp enter_at(zone, id, {x, y, z}) do
    guid = enter(zone, connection(), id: id, position: {x, y, z}, health: 100_000)
    collect_packets(200)
    guid
  end

  # The keypad's window opens (ServerSpellStart of 36565) and the client answers.
  defp enter_code(zone, guid, keypad, answer) do
    collect_packets(100)
    Instance.activate_unit(zone, guid, keypad)
    assert_receive {:sent, :server_spell_start, start, _}, 3_000
    {cast_id, spell4_id} = cast_of(start)
    assert spell4_id == @keypad_spell

    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, answer)
  end

  test "the door stands shut; the right code on the keypad opens it, and it closes again", %{
    id: id,
    zone: zone
  } do
    {x, y, z} = @keypad_at
    guid = enter_at(zone, id, {x, y, z - 1.0})

    assert [%{entity: %{guid: keypad}}] = creatures_of(zone, @keypad, @keypad_at, 0.1)
    door = door(zone)
    refute open?(zone, door)

    enter_code(zone, guid, keypad, 1)
    assert eventually(fn -> open?(zone, door) end, 5_000), "the right code did not open the door"

    trigger(zone, "ExoLab22Door", :on_timer, [:close, 1])
    assert eventually(fn -> not open?(zone, door) end, 3_000)
  end

  test "a wrong code leaves the door shut", %{id: id, zone: zone} do
    {x, y, z} = @keypad_at
    guid = enter_at(zone, id, {x, y, z - 1.0})

    assert [%{entity: %{guid: keypad}}] = creatures_of(zone, @keypad, @keypad_at, 0.1)
    door = door(zone)

    enter_code(zone, guid, keypad, 0)
    Process.sleep(500)
    refute open?(zone, door)
  end

  test "the panel on the inner side opens the door without a code", %{id: id, zone: zone} do
    {x, y, z} = @inner_panel_at
    guid = enter_at(zone, id, {x, y, z + 1.0})

    assert [%{entity: %{guid: panel}}] = creatures_of(zone, @inner_panel, @inner_panel_at, 0.1)
    door = door(zone)
    refute open?(zone, door)

    # Spell 83162, a normal cast of 2 s (the panel's activateSpellCastTime).
    Instance.activate_unit(zone, guid, panel)
    assert eventually(fn -> open?(zone, door) end, 6_000), "the inner panel did not open the door"
  end

  defp cast_of(start) do
    r = BezgelorProtocol.PacketReader.new(start)
    {:ok, cast_id, r} = BezgelorProtocol.PacketReader.read_uint32(r)
    {:ok, spell4_id, _} = BezgelorProtocol.PacketReader.read_bits(r, 18)
    {cast_id, spell4_id}
  end
end
