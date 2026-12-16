defmodule BezgelorWorld.Scripts.KelUlgarOsunDoorTest do
  @moduledoc """
  Player report (Wilderrun, Kel Ulgar): the Osun Door does not open. The door is Creature2 59905
  "Raid Key - Osun Door - MBC", a Simple unit (entity type 10) captured on map prop 5668806 with
  the generic Activate spell 1817 ("Unlocking", 1 s, 1 m) and nothing else to give: no quest, no
  prerequisite, no animation priority. Its model (display 26926,
  PRP_Cage_Generic_Rusty_Door_001.m3) has AP_State0_Idle (shut), AP_State0_State1 (opening) and
  AP_State1_Idle (open), and the client plays the idle of a unit's StandState, so the door opens
  only when the server says State1. These tests do what the player does: stand at the door and
  use it.
  """
  use BezgelorWorld.ScriptCase, async: false
  import Bitwise

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.KelUlgarOsunDoor

  @world 22
  @door 59_905
  @door_at {3492.694, -572.2542, -4249.886}
  @prop 5_668_806
  # Within the door's 1 m activate range, on the side the report was filed from.
  @beside {3492.7, -572.2, -4249.0}
  @state1 4

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    # The world's own scripts (the registry's), as on a live server.
    zone =
      start_zone(
        world_id: @world,
        instance_id: 812_000 + System.unique_integer([:positive]),
        scripts: nil
      )

    {:ok, id: id, zone: zone}
  end

  defp door(zone) do
    assert [%{entity: %{guid: guid}}] = creatures_of(zone, @door, @door_at, 1.0)
    guid
  end

  defp viewing(guid, conn) do
    CreatureViewers.add(guid, conn)
    on_exit(fn -> CreatureViewers.remove(guid, conn) end)
  end

  defp stats(zone, guid),
    do: ServerEntityCreate.from_creature(Instance.get_creature(zone, guid)).stats

  defp open?(zone, guid), do: {12, 2, @state1} in stats(zone, guid)

  # ServerEntityStandState: unit 32 bits, then the state in 4 bits.
  defp stand_state_sent?(guid, value) do
    eventually(
      fn ->
        receive do
          {:sent, :server_entity_stand_state, <<^guid::little-32, b, _::binary>>, _} ->
            (b &&& 0xF) == value
        after
          0 -> false
        end
      end,
      5_000
    )
  end

  test "the Osun Door stands shut on its map prop", %{zone: zone} do
    guid = door(zone)

    assert ServerEntityCreate.from_creature(Instance.get_creature(zone, guid)).active_prop_id ==
             @prop

    refute open?(zone, guid)
  end

  test "using the Osun Door opens it, and a player who sees it later sees it open", %{
    id: id,
    zone: zone
  } do
    conn = connection()

    player =
      enter(zone, conn,
        id: id,
        position: @beside,
        health: 10_000,
        character: [level: 37, faction_id: 166]
      )

    collect_packets(200)
    guid = door(zone)
    # The player's client has the door (a real connection records it when it is sent the unit).
    viewing(guid, conn)

    Instance.activate_unit(zone, player, guid)

    assert stand_state_sent?(guid, @state1), "no StandState State1 was sent for the door"
    assert open?(zone, guid), "the door is created shut for a player arriving after it opened"
  end

  test "the door shuts again when the timer of its latest use runs out", %{id: id, zone: zone} do
    conn = connection()
    player = enter(zone, conn, id: id, position: @beside, health: 10_000)
    collect_packets(200)
    guid = door(zone)
    # The player's client has the door (a real connection records it when it is sent the unit).
    viewing(guid, conn)

    Instance.activate_unit(zone, player, guid)
    assert eventually(fn -> open?(zone, guid) end, 5_000)

    # A timer made for an earlier use finds a newer one and does nothing.
    trigger(zone, "KelUlgarOsunDoor", :on_timer, [:close, 0])
    Process.sleep(300)
    assert open?(zone, guid)

    trigger(zone, "KelUlgarOsunDoor", :on_timer, [:close, 1])
    assert stand_state_sent?(guid, 3), "no StandState State0 was sent for the door"
    assert {12, 2, 3} in stats(zone, guid)
  end

  test "the script is bound to the Osun Door, and the designed value" do
    assert {KelUlgarOsunDoor, nil} in BezgelorWorld.Script.Registry.lookup(:creature, @door)
    assert KelUlgarOsunDoor.open_ms() == 600_000
  end
end
