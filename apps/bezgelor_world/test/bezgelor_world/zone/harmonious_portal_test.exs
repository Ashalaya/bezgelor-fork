defmodule BezgelorWorld.Zone.HarmoniousPortalTest do
  @moduledoc """
  "Occasionally, Power Uncorrupts" (quest 9068, Exile, Grimvault, world 1061; report 1371, 1986).
  Its step 16347 says "Enter the Harmonious Portal to get to the Keeper's Sanctuary" at the
  Terrace of Harmony (WorldLocation2 41563). The portal is Creature2 59643 "Harmonious Portal -
  Q9068" (CreationTypeEnum 10, a Simple unit with an activation prompt and no activate spell).
  The world database has no spawn of it, so no player can use it; the generator's
  `portal_link` rule places it at the step's marker, and the objective_teleports entry for the
  unit moves a player who uses it to the Keeper's Sanctuary (WorldLocation2 41564), the location the
  step's own text links. Derived (docs/design/designed-values.md, "Quest portals").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @portal 59_643
  @terrace 41_563
  @keepers_sanctuary 41_564
  @elder 52_780
  @elder_marker 41_565

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  # The portal has a prompt and no activate spell, so the client sends a plain activation
  # (ClientActivateUnit) and starts no spell. Nothing is awaited here: the teleport the
  # player gets is what each test asserts, so a press that does nothing fails the test.
  defp press(zone, guid, unit), do: Instance.activate_unit(zone, guid, unit, :plain)

  # The player walks from `from` to `to` in steps of 5 m, the way a client sends its moves.
  defp walk(zone, guid, {x1, y1, z1}, {x2, y2, z2}) do
    for i <- 1..5 do
      f = i / 5
      pos = {x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, z1 + (z2 - z1) * f}
      Instance.player_moved(zone, guid, pos, {0.0, 0.0, 0.0})
      collect_packets(200)
    end

    :ok
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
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

  # Quest 9068 is Exile (faction 167) at level 50.
  defp grimvault(id, at) do
    zone = start_zone(world_id: 1061, instance_id: 800_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 50, faction_id: 167],
        health: 100_000
      )

    collect_packets(200)
    {zone, guid}
  end

  test "the Harmonious Portal stands at the Terrace of Harmony while Power Uncorrupts is at its step",
       %{id: id} do
    quest(id, 9068, [0, 0, 0])
    at = marker(@terrace)
    {zone, _guid} = grimvault(id, at)

    assert [creature | _] = creatures_of(zone, @portal, at, 5.0)
    assert distance(creature.entity.position, at) < 0.5
  end

  test "using the Harmonious Portal moves the player to the Keeper's Sanctuary", %{id: id} do
    quest(id, 9068, [0, 0, 0])
    at = marker(@terrace)
    {zone, guid} = grimvault(id, at)

    [creature | _] = creatures_of(zone, @portal, at, 5.0)
    press(zone, guid, creature.entity.guid)

    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == 1061
    assert distance(location.position, marker(@keepers_sanctuary)) < 0.5
  end

  # The state of reports 1371 and 1986: 16347 already credited, the Corrupted Elder's kill (16348)
  # open, the player at the Terrace. The portal still stands and takes the player to the Keeper's
  # Sanctuary, where the Elder (52780) stands on the kill's marker (WorldLocation2 41565).
  test "with the portal step credited, the portal still takes the player to the Corrupted Elder",
       %{id: id} do
    quest(id, 9068, [1, 0, 0])
    at = marker(@terrace)
    {zone, guid} = grimvault(id, at)

    [creature | _] = creatures_of(zone, @portal, at, 5.0)
    refute MapSet.member?(Instance.hidden_units(zone, guid), creature.entity.guid)

    press(zone, guid, creature.entity.guid)
    assert_receive {:teleport_to, location}, 8_000
    assert distance(location.position, marker(@keepers_sanctuary)) < 0.5

    elder_at = marker(@elder_marker)
    assert [elder | _] = creatures_of(zone, @elder, elder_at, 5.0)
    refute MapSet.member?(Instance.hidden_units(zone, guid), elder.entity.guid)
  end

  # The step is a place (`ObjectiveRules.location_objective?/1`): it is credited within
  # 15 m of the marker. The portal must still be in view then, since the quest is held;
  # the gate may not be the step itself (bez-933 review: the portal vanished on arrival).
  test "walking in from 25 m credits the step, and the portal stays in view and still works",
       %{id: id} do
    quest(id, 9068, [0, 0, 0])
    at = marker(@terrace)
    {x, y, z} = at
    approach = {x - 25.0, y, z}
    {zone, guid} = grimvault(id, approach)

    [creature | _] = creatures_of(zone, @portal, at, 60.0)
    refute MapSet.member?(Instance.hidden_units(zone, guid), creature.entity.guid)

    walk(zone, guid, approach, at)

    assert eventually(
             fn -> get_in(MemoryStore.dump(id), [:quests, 9068, :objectives]) == [1, 0, 0] end,
             5_000
           )

    refute MapSet.member?(Instance.hidden_units(zone, guid), creature.entity.guid)

    press(zone, guid, creature.entity.guid)
    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == 1061
    assert distance(location.position, marker(@keepers_sanctuary)) < 0.5
  end
end
