defmodule BezgelorWorld.Zone.TresayneCapacitorsTest do
  @moduledoc """
  "Tresayne's Late Arrival" (7759, Wilderrun, the Strange Glade), the second half. Reports 2977,
  2984 and later: "Charge the Primal Capacitor" (objective 18011) stays at 0/3 and charging a
  capacitor does nothing; once the shard step (18016) is done the log greys out with no further
  step.

  The quest's three steps in the client tables (QuestObjective):

    * 14247, SucceedCSI (12), `data` the Primary Complex Charger 58866, count 1, marker
      WorldLocation2 44923;
    * 18016, VirtualCollect (32), `data` the virtual item 1054 (Eldan Energy Shard), count 5,
      flags 7 (0x1, 0x2 Sequential, 0x4), short text "Jump through $m(creature=58900)",
      marker 44922;
    * 18011, ActivateTargetGroupChecklist (14), `data` TargetGroup 8911 = the Primal Capacitor
      58867, count 3, flags 8 (Hidden), short text "First Capacitor", marker 44922.

  No player can press a capacitor. It has no activate spell, and the client offers the plain press
  (ClientActivateUnit) for a quest only on a unit an unfinished ActivateEntity2 (9) objective names
  (WildStar64 0x140479560 -> 0x1405fc900 -> 0x140553230); 18011 is type 14. Sent selectable (uiFlags
  less 0x80), it could be targeted and still not used (the 1.2.6 client test).

  The step the player does see says what charges them: 18016, "Jump through the Eldan Energy Shards to
  charge the Primal Capacitor in the Strange Glade". So the hidden 18011 is done with 18016
  (`ObjectiveRules.shard_charge?/1`). Designed (docs/design/designed-values.md, Quests).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.Creatures

  @moduletag timeout: 120_000

  @wilderrun 22
  @quest 7759
  @shard 58_900
  @capacitor 58_867
  @charger 58_866
  # WorldLocation2 44922, the marker of both 18016 and 18011, and its radius.
  @marker {[1440.6604, -685.333496, -3464.509766], 32.0}

  # The lookup tables the zone's first message builds (BezgelorWorld.Warmup) are built once here,
  # not inside the zone instance: Wilderrun has 25,524 creatures and its load would pay for them.
  setup_all do
    BezgelorWorld.Warmup.run()
    :ok
  end

  defp flat(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, z} -> (x - z) ** 2 end) |> Enum.sum() |> :math.sqrt()

  test "the spawn data places three Primal Capacitors in the Strange Glade of Wilderrun" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@wilderrun)
    capacitors = for d <- defs, d.creature_id == @capacitor, do: d
    {center, radius} = @marker
    {:ok, marker} = BezgelorData.Store.get_world_location(44_922)

    assert length(capacitors) == 3, "#{length(capacitors)} Primal Capacitors in Wilderrun"

    # The marker's own world zone is the glade, and every capacitor stands in it.
    for %{area_id: area_id} = capacitor <- capacitors,
        do:
          assert(
            area_id == marker.worldZoneId,
            "a capacitor outside the marker's zone: #{inspect(capacitor)}"
          )

    # The capture put them 32.4 to 38.8 m round the marker's centre, on the rim of its 32 m
    # circle: round the glade the step sends the player to, not at one point of it.
    for %{position: [px, _py, pz]} <- capacitors,
        do:
          assert(
            flat([px, pz], [Enum.at(center, 0), Enum.at(center, 2)]) <= radius + 10.0,
            "a capacitor away from the glade's marker: #{inspect({px, pz})}"
          )

    # Each of the three is a checklist bit of its own, or the client counts one press again.
    bits = capacitors |> Enum.map(& &1.quest_checklist_idx) |> Enum.sort()
    assert bits == [0, 1, 2], "the capacitors' checklist indices are #{inspect(bits)}"
  end

  test "the hidden capacitor step is the only one that follows the shards, and the capacitor is sent as its row is" do
    {:ok, info} = Info.get(@quest)
    assert [charger, shards, capacitors] = info.objectives
    assert {charger.id, shards.id, capacitors.id} == {14_247, 18_016, 18_011}
    assert Info.hidden?(capacitors) and not Info.hidden?(shards)

    assert ObjectiveRules.shard_charge?(capacitors)
    refute ObjectiveRules.shard_charge?(charger) or ObjectiveRules.shard_charge?(shards)

    # Nothing to press, so nothing to select either.
    assert BezgelorData.UnitFlags.get(@capacitor) == nil
  end

  test "a character saved with the shards done and the capacitors at 0/3 finishes at its next zone entry" do
    log =
      QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [1, 5, 0], reset: nil}])

    # What entering a zone runs (`PlayerQuests.zone_entered/4`): no objective of 7759 matches.
    assert {:ok, log, events} = QuestLog.objective_update_matching(log, fn _q, _o -> false end, 1)
    assert %{state: 2, objectives: [1, 5, 3]} = log.quests[@quest]
    assert Enum.any?(events, &match?({:save, %{id: @quest, state: 2}}, &1))
  end

  test "with shards still to go the capacitor step stays open" do
    log =
      QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [1, 4, 0], reset: nil}])

    assert {:ok, log, []} = QuestLog.objective_update_matching(log, fn _q, _o -> false end, 1)
    assert %{state: 1, objectives: [1, 4, 0]} = log.quests[@quest]
  end

  describe "the three steps in order" do
    setup do
      id = 72_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      # 7759 accepted, nothing done yet.
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [0, 0, 0],
        reset: nil
      })

      zone =
        start_zone(
          world_id: @wilderrun,
          instance_id: 820_000 + System.unique_integer([:positive])
        )

      {:ok, id: id, zone: zone}
    end

    defp quest(id), do: MemoryStore.dump(id) |> get_in([:quests, @quest])
    defp objectives(id), do: (quest(id) || %{})[:objectives]

    defp here(zone, id, position) do
      guid =
        enter(zone, connection(),
          id: id,
          position: position,
          character: [level: 37, faction_id: 167],
          health: 50_000
        )

      collect_packets(200)
      guid
    end

    test "the fifth shard charges the three capacitors and the quest is ready to hand in",
         %{id: id, zone: zone} do
      {[cx, cy, cz], _radius} = @marker

      assert [charger] = creatures_of(zone, @charger, {cx, cy, cz}, 40.0)
      {x, y, z} = charger.entity.position
      guid = here(zone, id, {x + 2.0, y, z + 2.0})

      # "Restore power to the Primary Complex Charger": the unit's activate spell, as the client
      # casts it (ClientActivateUnitCast).
      Instance.activate_unit(zone, guid, charger.entity.guid, :cast)
      _ = Instance.info(zone)

      assert eventually(fn -> objectives(id) == [1, 0, 0] end, 10_000),
             "the charger did not count: #{inspect(quest(id))}"

      # "Jump through the Eldan Energy Shards": five, passed through.
      shards = creatures_of(zone, @shard, {cx, cy, cz}, 40.0)
      assert length(shards) >= 5, "#{length(shards)} shards in the glade"

      for shard <- Enum.take(shards, 5) do
        {sx, sy, sz} = shard.entity.position
        Instance.player_moved(zone, guid, {sx + 0.3, sy, sz + 0.3}, nil)
        _ = Instance.info(zone)
      end

      assert eventually(fn -> objectives(id) == [1, 5, 3] end, 10_000),
             "the shards did not charge the capacitors: #{inspect(quest(id))}"

      assert (quest(id) || %{})[:state] == 2,
             "the quest is not ready to hand in: #{inspect(quest(id))}"

      # The client is told of both steps: its log shows the hand-in, not a blank step.
      packets = sent_quest_packets()
      assert Enum.any?(packets, &objective_update?(&1, 1)), inspect(packets)
      assert Enum.any?(packets, &objective_update?(&1, 2)), inspect(packets)

      assert script_errors(zone) == []
    end

    defp sent_quest_packets do
      receive do
        {:sent, :server_quest_objective_update, data, _verdict} ->
          [{:server_quest_objective_update, data} | sent_quest_packets()]
      after
        500 -> []
      end
    end

    # ServerQuestObjectiveUpdate: quest id 15 bits, objective index uint32, progress uint32.
    defp objective_update?({:server_quest_objective_update, data}, objective_index) do
      {:ok, 7759, reader} =
        BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)

      {:ok, index, reader} = BezgelorProtocol.PacketReader.read_uint32(reader)
      {:ok, progress, _reader} = BezgelorProtocol.PacketReader.read_uint32(reader)
      index == objective_index and progress > 0
    end

    defp objective_update?(_packet, _objective_index), do: false
  end
end
