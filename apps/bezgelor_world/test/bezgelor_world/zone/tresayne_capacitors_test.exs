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

  The Primal Capacitor has no activate spell (`spell4IdActivate00-03` 0) and a prompt id whose
  text is empty (`localizedTextIdActivateSpellText` 558959), so the client uses it with
  ClientActivateUnit, the plain press, as it uses the Murdered Aurin of "Stitched Together"
  (`ObjectiveRules.spell_less?/1`, which the server counts).

  Two things stopped the step. First, the server never offered the capacitors to a live client: the
  client's mouse pick skips a unit whose row has uiFlags 0x80, no AnimState prerequisite, no quest
  step (`questAnimStateId`) and no activation flag (WildStar64 0x1403a2290 -> 0x14046c6a0, the rule
  that sent the Snow Mound, the Squirg Egg and the Mark IX Rocket Bike through `BezgelorData.UnitFlags`).
  The Primary Complex Charger names the quest's own step (`questAnimStateId` 7759) and so is picked;
  the capacitors name nothing, so the client offered no cursor and no F prompt and sent no
  ClientActivateUnit at all. Second, the rule that decides which units a quest counts read the
  capacitors' `data` as a Creature2 id whenever one existed: Creature2 8911 is an unrelated row
  ("[PH] Image of High Sentinel Namriel"), so TargetGroup 8911's one member, 58867, was never read
  and nothing knew a quest counted the capacitors.

  The capacitors are sent with uiFlags 0x80 cleared (`BezgelorData.UnitFlags`), as the Snow Mound is.
  This file pins the three capacitors, the press, and the three steps in order.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise

  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}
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

  # The client's mouse pick skips a unit of the object archetype (uiFlags 0x80) that carries no
  # prerequisite for the client to read (0x1403a2290 -> 0x14046c6a0): a row with no AnimState
  # prerequisite, no quest step and no activation of its own. Such a unit cannot be pressed at all.
  defp pickable?(row) do
    (row.uiFlags &&& 0x80) == 0 or Map.get(row, :prerequisiteIdAnimState, 0) != 0 or
      Map.get(row, :questAnimStateId, 0) != 0 or Map.get(row, :activationFlags, 0) != 0
  end

  test "the client can pick the Primal Capacitor, so its plain press reaches the server" do
    {:ok, row} = BezgelorData.Store.get_creature_full(@capacitor)
    # The row is the reason: the object's display flags, and nothing the client could offer.
    assert (row.uiFlags &&& 0x80) != 0
    assert Map.get(row, :prerequisiteIdAnimState, 0) == 0
    assert Map.get(row, :questAnimStateId, 0) == 0
    assert Map.get(row, :activationFlags, 0) == 0

    packets = merge_unit_flags(@capacitor, 100)
    assert {_flags, ui_flags} = packets

    assert (ui_flags &&& 0x80) == 0,
           "the capacitor keeps uiFlags 0x80: the client never offers it"

    assert pickable?(row |> Map.put(:uiFlags, ui_flags))
  end

  # The unit as the server sends it: its Creature2 row with the bits `BezgelorData.UnitFlags` adds
  # or takes away.
  defp merge_unit_flags(creature_id, guid) do
    case BezgelorData.UnitFlags.get(creature_id) do
      nil ->
        :none

      {flags, ui_flags} ->
        {:ok, bin} =
          BezgelorProtocol.Packets.World.ServerUnitFlags.write(
            %BezgelorProtocol.Packets.World.ServerUnitFlags{
              unit_id: guid,
              flags: flags,
              ui_flags: ui_flags
            },
            BezgelorProtocol.PacketWriter.new()
          )

        <<^guid::little-32, flags::little-32, ui_flags::little-32>> =
          BezgelorProtocol.PacketWriter.to_binary(bin)

        {flags, ui_flags}
    end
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

    defp use(zone, guid, unit) do
      {x, y, z} = unit.entity.position
      Instance.player_moved(zone, guid, {x + 1.0, y, z + 1.0}, nil)
      _ = Instance.info(zone)
      Instance.activate_unit(zone, guid, unit.entity.guid, :plain)
      _ = Instance.info(zone)
    end

    test "the client is sent the capacitor step after 18016, and the three presses finish 18011 at 3/3",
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

      assert eventually(fn -> Enum.at(objectives(id), 1) == 5 end, 10_000),
             "the shards did not count: #{inspect(quest(id))}"

      # The step after 18016 is 18011, and the client is sent it: the quest log packet of the
      # update carries the quest's objectives in order, and 18011's is still offered.
      assert (quest(id) || %{})[:state] == 1,
             "the quest finished with 18011 at 0/3: #{inspect(quest(id))}"

      {:ok, info} = Info.get(@quest)
      assert Enum.at(info.objectives, 2).id == 18_011
      log = QuestLog.new([quest(id)])
      assert QuestLog.objective_active?(log, @quest, 2), "18011 is not offered after 18016"

      # The objective update the client gets for 18016 is the one that opens 18011, and the quest
      # list it re-reads carries 18011's own progress (0, before the presses).
      packets = sent_quest_packets()

      assert Enum.any?(packets, &objective_update?(&1, 1)),
             "no objective update for 18016 was sent: #{inspect(packets)}"

      %{active: [active]} = QuestLog.init_packet(log)
      assert length(active.objectives) == 3
      assert Enum.at(active.objectives, 2) == 0

      # "Charge the Primal Capacitor": the plain press, as the client sends it for a unit with
      # no activate spell.
      capacitors = creatures_of(zone, @capacitor, {cx, cy, cz}, 60.0)
      assert length(capacitors) == 3, "#{length(capacitors)} capacitors in the glade"

      # Each capacitor is sent pickable first: no uiFlags 0x80, so the client's mouse pick offers it.
      for capacitor <- capacitors do
        assert {_flags, ui_flags} =
                 capacitor
                 |> BezgelorProtocol.CreatureView.packets_for()
                 |> unit_flags_of(capacitor.entity.guid)

        assert (ui_flags &&& 0x80) == 0, "the capacitor is sent unpickable: no press can arrive"
      end

      for capacitor <- capacitors, do: use(zone, guid, capacitor)

      assert eventually(fn -> Enum.at(objectives(id), 2) == 3 end, 10_000),
             "the capacitors did not count: #{inspect(quest(id))}"

      assert (quest(id) || %{})[:state] == 2,
             "the quest is not ready to hand in: #{inspect(quest(id))}"

      assert script_errors(zone) == []
    end

    defp unit_flags_of(packets, guid) do
      case List.keyfind(packets, :server_unit_flags, 0) do
        {:server_unit_flags, bin} ->
          <<^guid::little-32, flags::little-32, ui_flags::little-32>> = bin
          {flags, ui_flags}

        nil ->
          :none
      end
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
