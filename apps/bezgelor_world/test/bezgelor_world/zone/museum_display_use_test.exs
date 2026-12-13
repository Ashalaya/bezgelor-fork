defmodule BezgelorWorld.Zone.MuseumDisplayUseTest do
  @moduledoc """
  Client test of release 1.2.1: "The relic displays in the Blue Horizon Museum and the New Imperial Museum of
  Illium appear on their pedestals once the relic is handed in." The tester saw no display. The display unit
  ("Relic Quest End", 53740 of "Loftite Crystal Skull" 9136; 53612 of 9092 in Illium) is shown once the pedestal
  is used (its `prerequisiteIdVisibility` 23854 is "objective 0 done OR quest completed") and carries the
  museum's activate spell 1817, so the tester pressed it. A press of a unit that nothing is waiting for was
  treated as using it up: the unit was taken out of the player's view for them, and stayed out.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @pedestal 53_739
  @display 53_740
  @quest 9136
  @skull_at {4253.442, -664.388, -1661.673}
  @near {4250.0, -664.388, -1661.0}

  setup do
    id = 73_100 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 832_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  defp unit(zone, creature_id), do: zone |> creatures_of(creature_id, @skull_at, 5.0) |> hd()

  defp use_unit(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)
    Process.sleep(2_400)
    _ = Instance.info(zone)
    collect_packets(100)
  end

  test "the display shows once the pedestal is used, and pressing it does not use it up", %{
    id: id,
    zone: zone
  } do
    guid =
      enter(zone, connection(), id: id, position: @near, character: [level: 10], health: 5_000)

    collect_packets(200)

    pedestal = unit(zone, @pedestal)
    display = unit(zone, @display)
    shown = display.entity.guid

    {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
    assert MapSet.member?(Instance.hidden_units(zone, guid), shown)

    use_unit(zone, guid, pedestal)
    refute MapSet.member?(Instance.hidden_units(zone, guid), shown)

    # Pressing the display (the tester did, three times) leaves it standing.
    for _ <- 1..3, do: use_unit(zone, guid, display)
    refute MapSet.member?(Instance.hidden_units(zone, guid), shown)

    # Handed in, it stays.
    Instance.quest_complete(zone, guid, @quest, 0, false)
    _ = Instance.info(zone)
    collect_packets(200)
    refute MapSet.member?(Instance.hidden_units(zone, guid), shown)
  end

  test "the display is sent at its designed height, not lowered onto the terrain", %{zone: zone} do
    # A unit created with the client's default movement state is lowered by the client onto the terrain under
    # it: under a museum floor that is below the floor, and the displayed relic stands out of sight. The
    # displays stand where they were placed (`keep_height`, as the scene props and lifts do).
    display = unit(zone, @display)
    assert display.spawn_def.keep_height == true

    packet = ServerEntityCreate.from_creature(display)
    assert packet.initial_commands == :explicit
    assert_in_delta elem(packet.position, 1), -664.388, 0.01

    # (the Illium display, 53612 of 9092, is the same rule)
    illium = start_zone(world_id: 22, instance_id: 833_000 + System.unique_integer([:positive]))
    [tech] = creatures_of(illium, 53_612, {-3372.154, -1033.205, -1673.113}, 5.0)
    assert tech.spawn_def.keep_height == true
    assert ServerEntityCreate.from_creature(tech).initial_commands == :explicit
  end

  test "it is still shown to a player who comes back after the hand-in", %{id: id, zone: zone} do
    guid =
      enter(zone, connection(), id: id, position: @near, character: [level: 10], health: 5_000)

    collect_packets(200)
    pedestal = unit(zone, @pedestal)
    shown = unit(zone, @display).entity.guid

    {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
    use_unit(zone, guid, pedestal)
    Instance.quest_complete(zone, guid, @quest, 0, false)
    _ = Instance.info(zone)

    Instance.leave(zone, guid)
    _ = Instance.info(zone)

    again =
      enter(zone, connection(), id: id, position: @near, character: [level: 10], health: 5_000)

    collect_packets(200)
    refute MapSet.member?(Instance.hidden_units(zone, again), shown)
  end
end
