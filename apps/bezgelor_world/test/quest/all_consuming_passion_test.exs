defmodule BezgelorWorld.Quest.AllConsumingPassionTest do
  @moduledoc """
  "An All-Consuming Passion" (Exile 8806, Dominion 8818, Whitevale; GitHub #969, reports 474, 1779, 1901). The
  quest asks the player to find the lost mate (an area), "Play the holorecording to lure the Dazed Mutation back"
  (SucceedCSI 15812 / 15825), "Observe the reunion" (ActivateEntity 15813 / 15826) and to kill the Loving
  Mutation (15817 / 15827). The step that does the work is a spell, "Play Recording" (Spell4 45251 for the
  Exile quest, 45342 for the Dominion one), that no table grants; the Dazed Mutation has no activate spell.
  The Dominion quest had no unit at its own markers (its creatures stand beside the Exile Varill Goldwood).

  Designed (docs/design/designed-values.md, Quests): the recording is the quest ability of the lure step, cast
  within reach of the Dazed Mutation; the reunion completes with the lure; the Dominion units stand at the
  Dominion markers, and the Loving Mutation shows only on the kill step (`Zone.VisibilityGates`). Switch
  `config :bezgelor_world, lure_recording: false`; the Dominion units carry `fezar_units`.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}
  alias BezgelorWorld.Zone.VisibilityGates

  @exile_quest 8806
  @dominion_quest 8818
  # Lure steps, the reunion after each, and the kills.
  @exile_lure 15_812
  @dominion_lure 15_825
  @exile_recording 45_251
  @dominion_recording 45_342
  @exile_mutation 56_731
  @dominion_mutation 46_429
  @loving_mutation 46_525
  # The Exile Varill Goldwood's marker (WorldLocation2 37879) and the Dominion Fezar's (37974).
  @varill {3711.02, -982.7485, 423.12}
  @fezar {3628.0166, -986.62, 379.0496}

  defp log(quest, progress),
    do: QuestLog.new([%{id: quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  describe "the recording" do
    test "is the ability of each lure step while the area step before it is done" do
      assert ZoneAbilities.spell_for(@exile_lure) == @exile_recording
      assert ZoneAbilities.spell_for(@dominion_lure) == @dominion_recording
      assert {@exile_recording, @exile_lure} in Abilities.wanted(log(@exile_quest, [1, 0, 0, 0]))

      assert {@dominion_recording, @dominion_lure} in Abilities.wanted(
               log(@dominion_quest, [1, 0, 0, 0])
             )

      # Not before the area is found, nor once the lure is done.
      refute {@exile_recording, @exile_lure} in Abilities.wanted(log(@exile_quest, [0, 0, 0, 0]))

      refute {@dominion_recording, @dominion_lure} in Abilities.wanted(
               log(@dominion_quest, [1, 1, 1, 0])
             )
    end

    test "the switch takes the links out" do
      Application.put_env(:bezgelor_world, :lure_recording, false)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :lure_recording) end)
      off = ZoneAbilities.with_designed(ZoneAbilities.parse(nil))
      refute Map.has_key?(off.links, @exile_lure)
      refute Map.has_key?(off.links, @dominion_lure)
    end
  end

  describe "the Dominion units" do
    test "stand at the Dominion markers, not only beside the Exile Varill" do
      units = for s <- DesignedSpawns.all()[51], s.quest_id == @dominion_quest, do: s

      for creature <- [@dominion_mutation, @loving_mutation] do
        assert Enum.any?(units, fn s ->
                 s.creature_id == creature and dist(List.to_tuple(s.position), @fezar) < 41.0
               end),
               "no unit of #{creature} at Fezar's marker"
      end

      assert Enum.all?(units, &(&1.switch == :fezar_units))
    end

    test "stand at Fezar by default, so the Dominion lure has its Dazed Mutation (report 474)" do
      units =
        for s <- DesignedSpawns.for_world(51), s.quest_id == @dominion_quest, do: s.creature_id

      assert @dominion_mutation in units
      assert @loving_mutation in units
    end
  end

  describe "the Loving Mutation" do
    # The Loving Mutation is what the Dazed Mutation becomes once she has devoured her mate (the
    # quest's summary, text 427048: "Once there, she lovingly devoured him before mutating again and
    # turning on you"), so it is there only for the kill step after the reunion (index 3).
    test "is not shown before the reunion, nor without the quest, nor once it is killed" do
      for quest <- [@exile_quest, @dominion_quest],
          progress <- [[0, 0, 0, 0], [1, 0, 0, 0]] do
        assert MapSet.member?(loving_hidden(log(quest, progress)), 0),
               "shown to #{quest} at #{inspect(progress)}"
      end

      assert MapSet.member?(loving_hidden(QuestLog.new()), 0)

      achieved =
        QuestLog.new([
          %{id: @exile_quest, state: 2, flags: 2, objectives: [1, 1, 1, 1], reset: nil}
        ])

      assert MapSet.member?(loving_hidden(achieved), 0)
    end

    test "is shown on the kill step of either quest" do
      refute MapSet.member?(loving_hidden(log(@exile_quest, [1, 1, 1, 0])), 0)
      refute MapSet.member?(loving_hidden(log(@dominion_quest, [1, 1, 1, 0])), 0)
    end
  end

  describe "in a zone" do
    test "Exile: the recording lures the Dazed Mutation, the reunion follows, the Loving Mutation's death ends it" do
      play(@exile_quest, @exile_recording, @exile_mutation, @varill, 167)
    end

    test "Dominion: the same at Fezar" do
      play(@dominion_quest, @dominion_recording, @dominion_mutation, @fezar, 166)
    end
  end

  defp play(quest, recording, mutation, {x, y, z} = at, faction) do
    id = 74_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: [1, 0, 0, 0],
      reset: nil
    })

    {world_id, _instance} = zone = start_zone()
    _dazed = spawn_creature(world_id, {x + 3.0, y, z}, creature_id: mutation, faction: 847)

    loving =
      spawn_creature(world_id, {x + 6.0, y, z}, creature_id: @loving_mutation, faction: 379)

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        health: 100_000,
        character: [level: 25, faction_id: faction]
      )

    collect_packets(200)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: recording,
      target_id: 0,
      client_cast_id: 7
    })

    # The lure and the reunion after it.
    assert eventually(fn -> match?([1, 1, 1, 0], objectives(id, quest)) end, 8_000),
           inspect(objectives(id, quest))

    Instance.damage_creature(zone, loving, guid, 1_000_000)

    assert eventually(fn -> quest(id, quest)[:state] == QuestLog.state(:achieved) end, 5_000),
           inspect(quest(id, quest))
  end

  # The Loving Mutation (unit 0) beside a Dazed Mutation (unit 1), as the designed spawns stand them.
  defp loving_hidden(log) do
    zone = %{
      creatures: %{
        0 => %{entity: %{creature_id: @loving_mutation}},
        1 => %{entity: %{creature_id: @dominion_mutation}}
      }
    }

    VisibilityGates.hidden(zone, VisibilityGates.index(zone), log)
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))

  defp quest(id, quest), do: id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{}
  defp objectives(id, quest), do: quest(id, quest)[:objectives]
end
