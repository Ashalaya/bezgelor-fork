defmodule BezgelorWorld.Zone.TeleportSpellDoorsTest do
  @moduledoc """
  Doors whose own activate spell moves the player (a Teleport effect, Spell4Effects effectType 65), used by a
  player with the reported quest state (issue 922).

  Report 2757 (1.2.3, Whitevale): the Hull Door of Fortune's Fool (Creature2 24438, Spell4 38645: Activate and
  Teleport to WorldLocation2 17979) let the player of "Portside of Starboard" (5578) in, and was gone when they
  came back for the rest of the quest: its use credits "Enter the Fortune's Fool through the hull door" (8232),
  and a unit a quest has no more use for is hidden. The inner door (24435, Spell4 41476) leads out to 17980.

  Reports 2540 and 2570 (1.2.2, Malgrave): the Control Panel of the Wreck of the Novus (35175, Spell4 38995,
  Teleport to 27470) and the one inside (35193, Spell4 38996, to 27471). The tests press both panels as a
  client beside them does.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  setup do
    id = 71_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp start(id, world, at, level) do
    zone = start_zone(world_id: world, instance_id: 810_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: level],
        health: 1_000_000
      )

    collect_packets(200)
    {zone, guid}
  end

  # ClientActivateUnitCast, and the yes/no window (if the spell has one) answered yes.
  defp press(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> :instant
    end
  end

  defp unit(zone, creature_id, near) do
    assert [creature | _] = creatures_of(zone, creature_id, near, 15.0)
    creature.entity.guid
  end

  defp quest(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp progress(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp assert_taken_to(world, marker) do
    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == world
    assert distance(location.position, marker(marker)) < 0.5
  end

  @hull_door 24_438
  @outside {4145.0, -996.0, -189.4}

  test "report 2757: the Hull Door that let the player in opens again after they come back out",
       %{
         id: id
       } do
    quest(id, 5578, [1, 1, 0, 0, 0])
    {zone, guid} = start(id, 51, @outside, 22)
    door = unit(zone, @hull_door, @outside)

    press(zone, guid, door)
    assert_taken_to(51, 17_979)

    BezgelorWorld.TestHelpers.wait_until(
      fn -> match?([_, _, 1 | _], progress(id, 5578)) end,
      3_000
    )

    refute_receive {:connection_message, {:hide_creature, ^door}}, 3_000

    # Back at the door with the captain still alive and Young Migisi still caged.
    Instance.player_moved(zone, guid, @outside, nil)
    collect_packets(200)
    press(zone, guid, door)
    assert_taken_to(51, 17_979)
  end

  test "report 2757: a player who logs in again at the door, with the door's step done, still gets in",
       %{id: id} do
    quest(id, 5578, [1, 1, 1, 0, 0])
    {zone, guid} = start(id, 51, @outside, 22)

    press(zone, guid, unit(zone, @hull_door, @outside))
    assert_taken_to(51, 17_979)
  end

  test "the door inside Fortune's Fool leads back out", %{id: id} do
    at = {3824.0, -1186.0, -312.0}
    {zone, guid} = start(id, 51, at, 22)
    press(zone, guid, unit(zone, 24_435, at))
    assert_taken_to(51, 17_980)
  end

  for {report, quest, objectives} <- [{2540, 7211, [0]}, {2570, 7210, [1, 0]}] do
    test "report #{report}: the Control Panel outside the Wreck of the Novus takes a player of #{quest} in",
         %{id: id} do
      quest(id, unquote(quest), unquote(objectives))
      at = {1545.6, -1031.0, 4441.3}
      {zone, guid} = start(id, 1061, at, 39)
      press(zone, guid, unit(zone, 35_175, at))
      assert_taken_to(1061, 27_470)
    end
  end

  test "the Control Panel inside the Wreck of the Novus leads back out", %{id: id} do
    at = {1914.9, -1031.0, 3919.0}
    {zone, guid} = start(id, 1061, at, 39)
    press(zone, guid, unit(zone, 35_193, at))
    assert_taken_to(1061, 27_471)
  end
end
