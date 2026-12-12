defmodule BezgelorWorld.Quest.LevellingBlockersTest do
  @moduledoc """
  The quest blockers the Dominion and Aurin day-one runs found (issues #342, #344, #345, #353, #354), each
  as the general rule that fixes the group and one quest that shows it, in the real Deradune, Ellevar and
  Everstar Grove data. Every packet the player is sent is checked against the client's parser.

    * #342 places: an EnterArea objective with no marker is placed by its QuestDirection; EnterZone is
      credited from the innermost zone the client reports, and a zone's parents count;
    * #344 a trail: a SucceedCSI on a unit nothing can use is reached, not activated;
    * #345 type 5 objectives: `data` naming a TargetGroup; a marker shared by sequential steps;
      QuestAdvanceObjective names a quest and an objective index;
    * #353 a VirtualCollect bought from a vendor;
    * #354 a giver that walks (harness knowledge).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @character_id 4747

  # WorldLocation2 positions (world_locations.json, world 22).
  @exo_lab_78_door {-5357.504883, -1002.364624, -1789.431885}
  # Exo-Lab 78's pad inside (WorldLocation2 20521, the exit marker of the lab's zone).
  @exo_lab_78_inside {-5379.339355, -1083.948364, -1874.475708}
  @martinus {-5025.47998, -1208.589966, -1791.02002}
  @mistclaw_trail {-3299.634277, -773.511414, -3949.014648}
  @veggie_target {-2620.413086, -798.955078, -3722.522705}
  @vern {-2581.31, -793.308, -3556.056}

  setup do
    # Markers (WorldLocation2) belong to a world: an instance of Deradune (22) of its own.
    instance_id = 900 + rem(System.unique_integer([:positive]), 90_000)
    {:ok, _} = InstanceSupervisor.start_instance(22, instance_id, %{id: 22, name: "Test"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(22, instance_id)
      MemoryStore.reset(@character_id)
    end)

    {:ok, zone: {22, instance_id}}
  end

  # -- helpers -------------------------------------------------------------------

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, position, level \\ 9) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Tester",
      level: level,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{id: @character_id, class: 1, race: 1, level: level, total_xp: 100_000, faction_id: 166}
    :ok = Instance.enter(zone, player, character, fake_connection())
    EntityId.player(@character_id)
  end

  defp seed(quest_id, objectives),
    do: MemoryStore.save_quest(@character_id, %{id: quest_id, state: 1, flags: 2, objectives: objectives, reset: nil})

  defp spawn_creature(zone, creature_id, position, overrides) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: 1000, position: position}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, Map.merge(%{faction1: 219, faction2: 219, entity_type: 0}, overrides))
      end)

    guid
  end

  defp receive_packet(opcode, timeout \\ 1_000) do
    assert_receive {:sent, ^opcode, data}, timeout
    if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data))
    decode(opcode, data)
  end

  defp decode(:server_quest_state_change, data) do
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, state, _} = PacketReader.read_uint32(r)
    %{quest_id: quest_id, state: state}
  end

  defp decode(:server_quest_objective_update, data) do
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, completed, _} = PacketReader.read_uint32(r)
    %{quest_id: quest_id, index: index, completed: completed}
  end

  defp decode(_opcode, data), do: data

  # The packets of a pure PlayerQuests call, checked by the client parser.
  defp checked(out) do
    for {:player, opcode, data} <- out do
      if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data))
      decode(opcode, data)
    end
  end

  defp quest_info(quests), do: %{character: %{id: nil, level: 12}, quests: QuestLog.new(quests), guid: 1}
  defp progress(info, quest_id), do: info.quests |> QuestLog.active() |> Enum.find(&(&1.id == quest_id)) |> Map.get(:objectives)

  # -- #342: places ----------------------------------------------------------------

  describe "EnterArea objectives without a marker are placed by their QuestDirection (#342)" do
    test "the objective keeps its own marker; the direction's first entry places one that has none" do
      {:ok, info} = Info.get(5758)
      by_id = Map.new(info.objectives, &{&1.id, &1})

      # 8610 has a marker of its own, 8609 only a direction (2113): entry 1056 -> WorldLocation2 18762, the
      # door; "Enter Exo-Lab 78 using the Eldan Teleporter" is done on the other side of it, at the lab's pad
      # (20521, #383: BezgelorWorld.Teleporters.beyond/1)
      assert by_id[8610].locations == [18772]
      assert by_id[8609].direction == [18762, 18772]
      assert by_id[8609].locations == [20521]
      assert ObjectiveRules.location_objective?(by_id[8609])

      {:ok, info} = Info.get(5693)
      assert [%{id: 8489, direction: direction, locations: [18401]}] = info.objectives
      # innermost zone first: the lab's depths, its corridors, its door, the hillside
      assert direction == [18401, 23712, 23710, 18545, 18741]
    end

    test "standing at the destination completes the objective, in a zone instance", %{zone: zone} do
      seed(5758, [1, 0, 0])
      guid = enter(zone, {-5300.0, -990.0, -1700.0})

      Instance.player_moved(zone, guid, {-5200.0, -990.0, -1750.0}, nil)
      refute_receive {:sent, :server_quest_objective_update, _}, 200

      # the door is not the place any more: the objective says "using the Eldan Teleporter"
      Instance.player_moved(zone, guid, @exo_lab_78_door, nil)
      refute_receive {:sent, :server_quest_objective_update, _}, 200

      Instance.player_moved(zone, guid, @exo_lab_78_inside, nil)
      assert %{quest_id: 5758, index: 1, completed: 1} = receive_packet(:server_quest_objective_update)
    end

    test "Into the Lab Below (5693) is done where Researcher Martinus stands", %{zone: zone} do
      seed(5693, [0])
      guid = enter(zone, {-5059.0, -965.0, -1929.0})
      Instance.player_moved(zone, guid, @martinus, nil)
      assert %{quest_id: 5693, index: 0, completed: 1} = receive_packet(:server_quest_objective_update)
      assert %{quest_id: 5693, state: 2} = receive_packet(:server_quest_state_change)
    end
  end

  describe "EnterZone counts the innermost zone the client reports and its parents (#342)" do
    test "Exo-Lab 79 (1263) has no marker of its own; the client reports a zone inside it" do
      {:ok, info} = Info.get(5714)
      o = Enum.find(info.objectives, &(&1.id == 8519))
      assert o.type == 17 and o.data == 1263

      # WorldZone 1294 (a corridor of the lab) is inside 1263, which is inside the Hillscourge (486)
      assert Knowledge.within_zone?(1294, 1263)
      assert Knowledge.within_zone?(1293, 1263)
      refute Knowledge.within_zone?(4322, 1263)

      {position, reported} = Knowledge.place_in_zone(22, 1263, o)
      assert Knowledge.within_zone?(reported, 1263)
      assert {_, _, _} = position
    end

    test "entering a zone inside the one the objective names completes it (5714, 6878, 8804)" do
      for {quest, objectives, leaf, index} <- [
            {5714, [1, 0, 0, 0], 1294, 1},
            {6878, [1, 0, 0], 1696, 1},
            {8804, [0, 0, 0, 0], 2569, 0}
          ] do
        info = quest_info([%{id: quest, state: 1, objectives: objectives}])
        {info, out} = PlayerQuests.zone_entered(info, 22, leaf)

        assert [%{quest_id: ^quest, index: ^index, completed: 1} | _] = checked(out)
        assert progress(info, quest) |> Enum.at(index) == 1
      end
    end

    test "every zone of the five quests has a place the harness can walk to" do
      for {zone, world} <- [{1263, 22}, {406, 22}, {1477, 990}] do
        assert {_position, reported} = Knowledge.place_in_zone(world, zone)
        assert Knowledge.within_zone?(reported, zone)
      end
    end
  end

  # -- #344: a trail ----------------------------------------------------------------

  describe "a SucceedCSI on a unit nothing can use is reached, not activated (#344)" do
    test "Mistclaw's Trail (creature 32369) has no activate spell and no prompt" do
      {:ok, info} = Info.get(6584)
      [trail, kill] = info.objectives

      assert trail.id == 14166 and trail.type == 12
      refute ObjectiveRules.spell_less?(32369)
      assert ObjectiveRules.trail?(trail)
      assert ObjectiveRules.location_objective?(trail)
      # the kill that follows is a kill, not a place
      refute ObjectiveRules.trail?(kill)
    end

    test "the marker (radius 30) completes the trail; the sequential kill waits for it", %{zone: zone} do
      seed(6584, [0, 0])
      guid = enter(zone, {-3400.0, -775.0, -3900.0}, 8)
      Instance.player_moved(zone, guid, @mistclaw_trail, nil)
      assert %{quest_id: 6584, index: 0, completed: 1} = receive_packet(:server_quest_objective_update)
    end

    test "units that can be used are not trails: the Mix-O-Matic, a Dig Spot" do
      for {objective_id, expected} <- [{10247, false}, {12826, false}] do
        {:ok, row} = Store.get_quest_objective(objective_id)

        o = %{
          id: row.id,
          type: row.type,
          data: row.data,
          flags: row.flags,
          target_group: row.targetGroupIdRewardPane,
          locations: [24474]
        }

        assert ObjectiveRules.trail?(o) == expected
      end
    end
  end

  # -- #345: nothing to activate ------------------------------------------------------

  describe "ActivateEntity whose data is a TargetGroup (#345)" do
    test "Into the Wild (5633) objective 8565: data 2815 is a group of the A37 Augmentors" do
      {:ok, info} = Info.get(5633)
      o = Enum.find(info.objectives, &(&1.id == 8565))
      assert {:ok, _} = Store.get_target_group(o.data)
      refute match?({:ok, _}, Store.get_creature_full(o.data))

      for kind <- [:kill, :activate, :interact] do
        assert ObjectiveRules.matches?(o, {kind, 26194}, MapSet.new(BezgelorWorld.Quest.Relations.target_groups(26194)))
      end

      refute ObjectiveRules.matches?(o, {:kill, 11062}, MapSet.new())
    end

    test "three Augmentors complete it and the undriven hidden step follows" do
      info = quest_info([%{id: 5633, state: 1, objectives: [1, 0, 0]}])

      {info, out} =
        Enum.reduce(1..3, {info, []}, fn _, {info, out} ->
          {info, more} = PlayerQuests.creature_killed(info, 26194)
          {info, out ++ more}
        end)

      assert [%{quest_id: 5633, index: 1, completed: 1} | _] = checked(out)
      assert progress(info, 5633) == [1, 3, 2]
      assert [%{state: 2}] = QuestLog.active(info.quests)
    end
  end

  describe "consecutive steps at one marker (#345)" do
    # With the prototypes as quest abilities (the default, `Scripts.NoRefunds`, GitHub #1725) the steps are no
    # places; the switch brings the stand-in back.
    setup do
      Application.put_env(:bezgelor_world, :veggie_cannons, false)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :veggie_cannons) end)
    end

    test "No Refunds (6779): standing at the target does the four Veggie Cannon steps in order" do
      info = quest_info([%{id: 6779, state: 1, objectives: [1, 0, 0, 0, 0]}])
      {info, out} = PlayerQuests.moved(info, 22, @veggie_target)

      assert [%{index: 1}, %{index: 2}, %{index: 3}, %{index: 4}, %{state: 2}] = checked(out) |> Enum.map(&Map.take(&1, [:index, :state]))
      assert progress(info, 6779) == [1, 1, 1, 1, 1]
    end

    test "the first step still waits for the one before it" do
      info = quest_info([%{id: 6779, state: 1, objectives: [0, 0, 0, 0, 0]}])
      {info, out} = PlayerQuests.moved(info, 22, @veggie_target)
      assert out == []
      assert progress(info, 6779) == [0, 0, 0, 0, 0]
    end
  end

  describe "QuestAdvanceObjective names a quest and an objective index (#345)" do
    test "spell 76789 \"Q6612 - Knockback + Advance\": Quest2 6612, objective index 3 and 4" do
      rows = for e <- Store.list(:spell4_effects), e.spellId == 76789, e.effectType == 0x2A, do: {e.dataBits00, e.dataBits01, e.dataBits02}
      assert Enum.sort(rows) == [{6612, 3, 1}, {6612, 4, 1}]

      # the quest's objectives, by index: Mix-O-Matic (3) and Boil-O-Matic (4)
      {:ok, info} = Info.get(6612)
      assert Enum.map(info.objectives, & &1.id) == [10244, 10245, 10246, 10247, 10248]
    end

    test "the effect becomes a step action for the quest and the index, not an objective id" do
      {:ok, effect} = Store.get(:spell4_effects, 199_297)
      assert effect.dataBits00 == 6612 and effect.dataBits01 == 3

      # The row's target prerequisite is IsObjectiveActive (43): the quest is at step 3,
      # the three before it done (Mix-O-Matic).
      {:ok, quest_info} = Info.get(6612)

      progress =
        quest_info.objectives
        |> Enum.with_index()
        |> Enum.map(fn {o, i} -> if i < 3, do: Info.max_progress(o), else: 0 end)

      log = QuestLog.new([%{id: 6612, state: 1, flags: 0, objectives: progress, reset: nil}])

      unit = fn guid, type ->
        %{
          guid: guid,
          type: type,
          faction: 166,
          level: 12,
          health: 1000,
          max_health: 1000,
          alive?: true,
          position: {0.0, 0.0, 0.0},
          quests: log,
          vitals: %{},
          auras: [],
          spells: %{}
        }
      end

      caster = unit.(1, :player)
      targets = [%{flags: 0x02, unit: unit.(2, :player), effects: []}]
      {_targets, actions, _proxies} = Caster.run_effect(effect, %{id: 76789, duration: 0}, caster, {targets, [], []}, %{effect_id: fn -> 1 end, random: fn low, _high -> low end}, %{})
      assert actions == [{:quest_advance_step, 2, 6612, 3, 1}]
    end

    test "advancing index 3 progresses the Mix-O-Matic step once the three before it are done" do
      info = quest_info([%{id: 6612, state: 1, objectives: [1, 1, 1, 0, 0]}])
      {info, out} = PlayerQuests.objective_advanced(info, 6612, 3, 1)
      assert [%{quest_id: 6612, index: 3, completed: 1}] = checked(out)
      assert progress(info, 6612) == [1, 1, 1, 1, 0]

      # step 4 waits for step 3, and the index of another quest does nothing
      {info, out} = PlayerQuests.objective_advanced(info, 5633, 0, 1)
      assert out == []
      assert progress(info, 6612) == [1, 1, 1, 1, 0]
    end
  end

  # -- #353: buying a virtual item -------------------------------------------------------

  describe "a VirtualCollect bought from a vendor of its TargetGroup (#353)" do
    test "Oxian Oil (Item2 17861, type 170) is the twin of virtual item 181; Vern Virius sells it" do
      {:ok, info} = Info.get(6612)
      o = Enum.find(info.objectives, &(&1.id == 10245))
      groups = BezgelorWorld.Quest.Relations.target_groups(31335)

      assert ObjectiveRules.purchase_matches?(o, 17861, groups)
      # another item he sells, an item of another name, another vendor
      refute ObjectiveRules.purchase_matches?(o, 13164, groups)
      refute ObjectiveRules.purchase_matches?(o, 17861, MapSet.new())

      assert {:ok, %{items: items}} = BezgelorWorld.Vendor.stock(31335)
      assert Enum.any?(items, &(&1.item_id == 17861))
    end

    test "the purchase credits the objective; the wrong item does not" do
      info = quest_info([%{id: 6612, state: 1, objectives: [0, 0, 0, 0, 0]}])

      assert {_, []} = PlayerQuests.purchased(info, 31335, 13164)
      assert {_, []} = PlayerQuests.purchased(info, 30140, 17861)

      {info, out} = PlayerQuests.purchased(info, 31335, 17861)
      assert [%{quest_id: 6612, index: 1, completed: 1}] = checked(out)
      assert progress(info, 6612) == [0, 1, 0, 0, 0]
    end

    test "ClientVendorPurchase tells the zone, which credits the quest of the player at the shop", %{zone: zone} do
      seed(6612, [0, 0, 0, 0, 0])
      vendor = spawn_creature(zone, 31335, @vern, %{faction1: 170, faction2: 170})
      guid = enter(zone, @vern, 12)

      Instance.vendor_purchase(zone, guid, vendor, 13164)
      refute_receive {:sent, :server_quest_objective_update, _}, 200

      Instance.vendor_purchase(zone, guid, vendor, 17861)
      assert %{quest_id: 6612, index: 1, completed: 1} = receive_packet(:server_quest_objective_update)
    end
  end

  # -- #354: a giver that walks ---------------------------------------------------------------

  describe "a giver on a spline patrol is found along it (#354)" do
    test "Farmer Horato (30319) walks 200 units from his spawn" do
      spawn = {-2289.679, -741.2382, -2985.454}
      radius = Knowledge.patrol_radius(22, 30319, spawn)
      assert radius > 150 and radius < 260

      # standing creatures need no more than the usual search
      assert Knowledge.patrol_radius(22, 30140, {-2344.935, -769.7645, -3478.303}) == 0.0
    end
  end
end
