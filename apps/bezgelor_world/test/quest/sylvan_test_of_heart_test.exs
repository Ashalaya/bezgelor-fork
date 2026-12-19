defmodule BezgelorWorld.Quest.SylvanTestOfHeartTest do
  @moduledoc """
  "Sylvan Test of Heart" (7025): after "deliver the Primal Life Energy" (12891, count 10) come two hidden,
  required steps with no text, 12833 and 12834 (count 5 each), whose `data` read as TargetGroups of Junction
  Zeta units far from the Sylvan Glade. Delivering did the shown step and the quest never completed (player
  reports 1952 and 1953). Read as the two root tallies of the delivery: they are done with it.

  GitHub #1092: the energy itself (`BezgelorWorld.Quest.PrimalLifeEnergy`, invented by owner decision, needs
  confirmation). Primal Life Anomalies stand by the tree; moving through one gives the energy (Spell4 36774)
  and does "Jump through Primal Life Energy" (12888); each delivery at the roots needs the energy and uses
  it. Neither step is done any longer by walking to its marker, which made progress look random.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{PlayerQuests, VisibilityGates}

  @quest 7025
  @energy_spell 36_774
  @anomaly 33_564
  @exile 167
  # WorldLocation2 25522 and 25523, the Elder Wisdom Tree's roots.
  @roots {2816.696, -883.84, -2521.158}
  @second_roots {2813.123, -883.068, -2468.413}
  # WorldLocation2 25910, the marker of "Jump through Primal Life Energy" (12888).
  @energy {2799.959, -882.095, -2524.604}

  defp player(objectives) do
    %{
      character: %{id: nil, level: 10},
      quests: QuestLog.new([%{id: @quest, state: 1, objectives: objectives}]),
      guid: 1
    }
  end

  defp quest(player), do: Enum.find(QuestLog.active(player.quests), &(&1.id == @quest))

  test "walking to the energy marker and the roots no longer does the steps" do
    player = player([1, 0, 0, 0, 0])

    {player, _out} = PlayerQuests.moved(player, 51, @energy)
    {player, _out} = PlayerQuests.moved(player, 51, @roots)
    {player, _out} = PlayerQuests.moved(player, 51, @second_roots)

    assert %{state: 1, objectives: [1, 0, 0, 0, 0]} = quest(player)
  end

  test "ten deliveries achieve the quest, with the two root tallies" do
    player =
      Enum.reduce(1..10, player([1, 1, 0, 0, 0]), fn _, player ->
        {player, _out} = PlayerQuests.energy_delivered(player)
        player
      end)

    assert %{state: 2, objectives: [1, 1, 10, 5, 5]} = quest(player)
  end

  # GitHub #2396 (reports 2871, 2872): the anomalies carry Prerequisite 12357, IsObjectiveActive 7025 index 1
  # ("Jump through Primal Life Energy", count 1). The first pass through one does that step, so every anomaly
  # left the player's view while the ten deliveries (12891, index 2) were still to make, though they could
  # still be passed through.
  describe "the Primal Life Anomalies (33564, 51857) stay in view while energy is wanted" do
    defp anomalies_hidden(log) do
      zone = %{
        creatures: %{
          0 => %{entity: %{creature_id: @anomaly}},
          1 => %{entity: %{creature_id: 51_857}}
        }
      }

      VisibilityGates.hidden(zone, VisibilityGates.index(zone), log)
    end

    defp log(objectives, state \\ 1),
      do: QuestLog.new([%{id: @quest, state: state, objectives: objectives}])

    test "before the first energy is collected" do
      assert anomalies_hidden(log([1, 0, 0, 0, 0])) == MapSet.new()
    end

    test "after it, while the deliveries are open" do
      assert anomalies_hidden(log([1, 1, 0, 0, 0])) == MapSet.new()
      assert anomalies_hidden(log([1, 1, 7, 3, 3])) == MapSet.new()
    end

    test "not before the talk with Yaenna, once the quest is achieved, or without the quest" do
      assert anomalies_hidden(log([0, 0, 0, 0, 0])) == MapSet.new([0, 1])
      assert anomalies_hidden(log([1, 1, 10, 5, 5], 2)) == MapSet.new([0, 1])
      assert anomalies_hidden(QuestLog.new()) == MapSet.new([0, 1])
    end
  end

  describe "an Exile by the Elder Wisdom Tree after the talk with Yaenna" do
    setup do
      id = 75_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [1, 0, 0, 0, 0],
        reset: nil
      })

      zone = start_zone(world_id: 51, instance_id: 850_000 + System.unique_integer([:positive]))
      {x, y, z} = @energy

      guid =
        enter(zone, connection(),
          id: id,
          position: {x - 15.0, y, z},
          character: [level: 10, faction_id: @exile, race: 1]
        )

      collect_packets(200)
      {:ok, id: id, zone: zone, guid: guid}
    end

    test "four Primal Life Anomalies stand by the tree", %{zone: zone} do
      assert length(creatures_of(zone, @anomaly, @energy, 12.0)) == 4
    end

    test "moving through an anomaly gives the energy, and the roots take it once", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      # At the roots without the energy: nothing.
      move(zone, guid, @roots)
      assert progress(id) == [1, 0, 0, 0, 0]

      collect(zone, guid)

      assert eventually(fn -> @energy_spell in auras(zone, guid) end, 2_000),
             "the energy is given"

      assert eventually(fn -> progress(id) == [1, 1, 0, 0, 0] end, 2_000), "12888 is done"

      # 7 m from the root, past the anomaly nearest it: the energy is still to be carried there.
      assert @energy_spell in auras(zone, guid), "the energy is kept until the roots"

      deliver_at(zone, guid, @roots)
      assert eventually(fn -> progress(id) == [1, 1, 1, 0, 0] end, 2_000), "one delivery"

      assert eventually(fn -> @energy_spell not in auras(zone, guid) end, 2_000),
             "the energy is used"

      # Still at the roots, with no energy: no second delivery.
      {rx, ry, rz} = @roots
      move(zone, guid, {rx + 0.3, ry, rz})
      assert progress(id) == [1, 1, 1, 0, 0]
    end

    # Both steps of `collect/2` pass through the anomaly. A second cast of the energy would be held back by
    # the global cooldown (about 0.5 s) and land after the delivery: energy nobody collected.
    test "passing through twice and delivering at once leaves no energy behind", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      move(zone, guid, @roots)
      collect(zone, guid)
      deliver_at(zone, guid, @roots)
      assert progress(id) == [1, 1, 1, 0, 0]

      Process.sleep(1_500)
      assert @energy_spell not in auras(zone, guid), "energy came back after the delivery"
    end

    test "ten trips achieve the quest", %{id: id, zone: zone, guid: guid} do
      for n <- 1..10 do
        collect(zone, guid)
        assert eventually(fn -> @energy_spell in auras(zone, guid) end, 2_000)
        deliver_at(zone, guid, if(rem(n, 2) == 0, do: @second_roots, else: @roots))
        assert eventually(fn -> Enum.at(progress(id), 2) == n end, 2_000), "delivery #{n}"
      end

      assert eventually(fn -> quest_state(id) == QuestLog.state(:achieved) end, 2_000)
      assert progress(id) == [1, 1, 10, 5, 5]
    end
  end

  # From 5 m west of the anomaly nearest the roots through it to 5 m east of it (one step, under the 20 m
  # of a relocation). The nearest, so that the next step to the roots passes through no other anomaly.
  defp collect(zone, guid) do
    {rx, _, rz} = @roots

    {x, y, z} =
      zone
      |> creatures_of(@anomaly, @energy, 12.0)
      |> Enum.map(& &1.entity.position)
      |> Enum.min_by(fn {x, _, z} -> (x - rx) ** 2 + (z - rz) ** 2 end)

    move(zone, guid, {x - 5.0, y, z})
    move(zone, guid, {x + 5.0, y, z})
  end

  # The roots are within 20 m of the anomalies, the second roots are not: walk there in steps.
  defp deliver_at(zone, guid, {x, y, z} = at) do
    if at == @second_roots, do: move(zone, guid, {x, y, z - 25.0})
    move(zone, guid, at)
  end

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
  end

  defp quest_record(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{}
  defp progress(id), do: quest_record(id)[:objectives]
  defp quest_state(id), do: quest_record(id)[:state]

  defp auras(zone, guid),
    do: ((Instance.spell_state(zone, guid) || %{})[:auras] || []) |> Enum.map(& &1.spell4_id)
end
