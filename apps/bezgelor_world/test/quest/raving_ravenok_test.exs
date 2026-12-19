defmodule BezgelorWorld.Quest.RavingRavenokTest do
  @moduledoc """
  "Raving Ravenok" (Quest2 6597, Ellevar; GitHub #2260): "Catch Escaped Ravenok using Splorg Bait at
  Mistymurk Shore and return them to Dio at Mistymurk Camp" (QuestObjective 12876) was done by killing
  five of them, as nothing gave the player the bait.

  The client tables have the step: Spell4 36683 "Throw Splorg Bait - Q6597 Obj0" (1 s, 30 m, cast group
  TargetGroup 4305 = the Escaped Ravenok 33483), its cast prerequisite 12422 (fewer than 5 stacks of
  Spell4 37625 "Slowed - Q6597", "You're slowed by the trailing Ravenok!") and WorldLocation2 25807, the
  place in the camp the objective's text names. `BezgelorWorld.Scripts.RavingRavenok` runs it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}
  alias BezgelorWorld.Scripts.RavingRavenok
  alias BezgelorWorld.Spell.Auras

  @quest 6597
  @catch_step 12_876
  @bait_spell 36_683
  @slowed 37_625
  @ravenok 33_483
  # The bait's 4 s cooldown starts when its 1 s cast goes off, inside `throw_bait/3`.
  @cooldown_ms 4_200
  @dominion 166
  # WorldLocation2 25805 "Mistymurk Shore" (110 m) and 25807 in the camp; no Escaped Ravenok spawns
  # within 80 m of the camp.
  @shore {-2501.0, -797.0, -3079.1}
  @camp {-2477.0, -763.8, -2944.1}

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, log_row([0, 0]))

    zone =
      start_zone(
        world_id: 22,
        instance_id: 866_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, :all, RavingRavenok, nil},
          {:spell, [@bait_spell], RavingRavenok.Bait, nil}
        ]
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: @shore,
        character: [level: 9, faction_id: @dominion, race: 5]
      )

    {:ok, id: id, zone: zone, guid: guid}
  end

  test "Throw Splorg Bait is the catch's ability on the tracker while it is open" do
    assert ZoneAbilities.spell_for(@catch_step) == @bait_spell
    assert ZoneAbilities.radius(@bait_spell) == 30.0
    assert {@bait_spell, @catch_step} in Abilities.wanted(QuestLog.new([log_row([3, 0])]))
    refute Abilities.allowed?(QuestLog.new([log_row([5, 0])]), @bait_spell)
  end

  test "killing an Escaped Ravenok does not catch it", %{id: id, zone: zone, guid: guid} do
    [ravenok | _] = wild(zone, guid)
    damage(zone, ravenok.entity.guid, guid, 1_000_000)
    assert eventually(fn -> ravenok.entity.guid not in alive(zone) end, 3_000)
    Process.sleep(500)
    assert objectives(id) == [0, 0]
  end

  test "two are caught, trail the player, and count when brought to the camp", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    [a, b | _] = wild(zone, guid)
    throw_bait(zone, guid, a)
    assert caught?(zone, guid, a)
    assert eventually(fn -> slowed(zone, guid) == 1 end, 2_000), "one stack of Slowed"
    assert objectives(id) == [0, 0], "the catch alone counts nothing"

    Process.sleep(@cooldown_ms)
    throw_bait(zone, guid, b)
    assert caught?(zone, guid, b)
    assert eventually(fn -> slowed(zone, guid) == 2 end, 2_000), "a stack for each ravenok"

    Process.sleep(3_500)
    Instance.player_moved(zone, guid, @camp, nil)
    assert eventually(fn -> objectives(id) == [2, 0] end, 3_000), inspect(objectives(id))
    assert eventually(fn -> slowed(zone, guid) == 0 end, 2_000)
    assert eventually(fn -> trailing(zone) == [] end, 2_000)

    # The shore's own two are in the player's view again.
    assert hidden(zone, guid) == MapSet.new()
  end

  test "the trailing ravenok follows the player", %{zone: zone, guid: guid} do
    [a | _] = wild(zone, guid)
    throw_bait(zone, guid, a)
    assert caught?(zone, guid, a)

    {x, y, z} = a.entity.position
    to = {x + 20.0, y, z}
    Instance.player_moved(zone, guid, to, nil)

    assert eventually(
             fn ->
               Enum.any?(trailing(zone), &(distance(&1.entity.position, to) < 8.0))
             end,
             12_000
           )
  end

  test "a sixth is not caught while five trail", %{zone: zone, guid: guid} do
    six = zone |> wild(guid) |> Enum.take(6)
    assert length(six) == 6

    for ravenok <- six do
      throw_bait(zone, guid, ravenok)
      Process.sleep(@cooldown_ms)
    end

    assert length(trailing(zone)) == 5
    assert slowed(zone, guid) == 5
    refute List.last(six).entity.guid in hidden(zone, guid)
  end

  test "abandoning the quest lets the trailing ravenok go", %{zone: zone, guid: guid} do
    [a | _] = wild(zone, guid)
    throw_bait(zone, guid, a)
    assert caught?(zone, guid, a)

    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> trailing(zone) == [] end, 3_000)
    assert eventually(fn -> slowed(zone, guid) == 0 end, 2_000)
    refute a.entity.guid in hidden(zone, guid)
  end

  defp log_row(progress),
    do: %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  # The shore's own Escaped Ravenok the player sees, nearest the shore's middle first.
  defp wild(zone, guid) do
    hidden = hidden(zone, guid)
    copies = MapSet.new(trailing(zone), & &1.entity.guid)

    zone
    |> creatures_of(@ravenok, @shore, 200.0)
    |> Enum.reject(&(&1.entity.guid in hidden or &1.entity.guid in copies))
    |> Enum.sort_by(&distance(&1.entity.position, @shore))
  end

  # The copies that trail a player: units for one player alone.
  defp trailing(zone) do
    for c <- state(zone).zone_creatures.creatures |> Map.values(),
        c.entity.creature_id == @ravenok,
        get_in(c, [:spawn_def, :only_for]) != nil,
        do: c
  end

  defp alive(zone),
    do:
      for(
        c <- creatures_of(zone, @ravenok, @shore, 200.0),
        c.ai.state != :dead,
        do: c.entity.guid
      )

  # The press at a ravenok from 3 m away, and its 1 s cast.
  defp throw_bait(zone, guid, ravenok) do
    {x, y, z} = ravenok.entity.position
    Instance.player_moved(zone, guid, {x - 3.0, y, z}, nil)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @bait_spell,
      target_id: ravenok.entity.guid,
      client_cast_id: System.unique_integer([:positive])
    })

    Process.sleep(1_300)
    _ = Instance.info(zone)
  end

  defp caught?(zone, guid, ravenok),
    do: eventually(fn -> ravenok.entity.guid in hidden(zone, guid) end, 3_000)

  defp hidden(zone, guid),
    do: Map.get(state(zone).player_info[guid], :script_hidden) || MapSet.new()

  defp slowed(zone, guid) do
    (Map.get(state(zone).player_info[guid], :auras) || %{})
    |> Auras.stack_counts()
    |> Map.get(@slowed, 0)
  end

  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
