defmodule BezgelorWorld.Quest.MaintainingHonorTest do
  @moduledoc """
  "Maintaining One's Honor" (Quest2 3166, Dominion, Deradune, reports 607 and 1447): free Firewalker
  Jarrok (Creature2 9799) from the Mercenary Prison Cage (9885; QuestObjective 4122, SucceedCSI),
  then slay him (7882, KillCreature, sequential). The quest's completed summary (text 89781): "When
  freed, he demanded a warrior's death and attacked."

  Jarrok is Friendly To All (Faction2 219), which never starts a fight, and as a quest kill target
  (`Faction.kill_target?/1`) he could be fought from the start: players killed him in his cage
  before freeing him, which counted nothing (the kill step waits on the cage), and after freeing
  him he stood there and never attacked. Now a Friendly To All unit that a one-side quest asks to
  kill only after a required SucceedCSI step (the cage) is held by that step: at peace until it is
  done, then the quest's foes rule (`Quest.Foes`) turns him and he attacks.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{CreatureViewers, DesignedSpawns, Faction}
  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.Quest.{Foes, MemoryStore, QuestLog}
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @character_id 4749
  @quest 3166
  @jarrok 9_799
  @cage 9_885
  @dominion 166
  @friendly_to_all 219

  defp log(objectives),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 0, objectives: objectives, reset: nil}])

  defp player, do: %{faction: @dominion, reputation: %{}}
  defp jarrok_unit, do: %{type: :creature, faction: @friendly_to_all, creature_id: @jarrok}

  describe "the rule" do
    test "Jarrok cannot be fought while caged" do
      refute Faction.kill_target?(@jarrok)
      refute Faction.units_hostile?(Map.put(player(), :type, :player), jarrok_unit())
    end

    test "freeing him makes him a foe to turn" do
      assert Foes.wanted(log([0, 0])) == MapSet.new()
      assert Foes.wanted(log([1, 0])) == MapSet.new([@jarrok])
      assert Foes.turn?(player(), jarrok_unit())
    end

    test "only Jarrok is held this way: a Friendly To All kill target named after an optional or no step stays fightable" do
      # Cubig Squared (13714, 3901): the cloning step before it is optional.
      assert Faction.kill_target?(13_714)
      # The New Player Experience's Sim-Turrets and construct: no SucceedCSI step before them.
      for id <- [73_494, 74_862, 73_499], do: assert(Faction.kill_target?(id))
    end
  end

  describe "in Deradune (world 22)" do
    setup do
      instance_id = 900 + rem(System.unique_integer([:positive]), 90_000)
      {:ok, _} = InstanceSupervisor.start_instance(22, instance_id, %{id: 22, name: "Test"})
      MemoryStore.reset(@character_id)

      on_exit(fn ->
        InstanceSupervisor.stop_instance(22, instance_id)
        MemoryStore.reset(@character_id)
      end)

      {:ok, zone: {22, instance_id}}
    end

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

    test "Jarrok is at peace in his cage; freed, he turns and attacks, and his death counts", %{
      zone: zone
    } do
      MemoryStore.save_quest(@character_id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [0, 0],
        reset: nil
      })

      {:ok, %{creature_spawns: captured}} = Store.get_creature_spawns(22)
      cage_at = Enum.find(captured, &(&1.creature_id == @cage)).position
      assert Enum.find(DesignedSpawns.for_world(22), &(&1.creature_id == @jarrok))
      [x, y, z] = cage_at

      player = %Entity{
        guid: EntityId.player(@character_id),
        type: :player,
        name: "Tester",
        level: 9,
        position: {x + 3.0, y, z},
        rotation: {0.0, 0.0, 0.0},
        health: 900,
        max_health: 900
      }

      character = %{
        id: @character_id,
        class: 1,
        race: 1,
        level: 9,
        total_xp: 14_000,
        faction_id: @dominion
      }

      conn = fake_connection()
      :ok = Instance.enter(zone, player, character, conn)
      guid = player.guid

      near = Instance.creatures_in_range(zone, {x, y, z}, 10.0)
      [jarrok] = for c <- near, c.entity.creature_id == @jarrok, do: c.entity.guid
      [cage] = for c <- near, c.entity.creature_id == @cage, do: c.entity.guid
      CreatureViewers.add(jarrok, conn)

      # Caged: the player cannot fight him.
      c = Instance.get_creature(zone, jarrok)
      assert c.entity.faction == @friendly_to_all
      refute Faction.units_hostile?(Map.put(player(), :type, :player), Unit.from_creature(c))

      # Opening the cage frees him (objective 0) ...
      Instance.activate_unit(zone, guid, cage, :cast)
      Process.sleep(Knowledge.activate_cast_time(@cage) + 300)
      assert objective_updated?(@quest, 0)

      # ... and he turns on the player.
      c = Instance.get_creature(zone, jarrok)
      assert c.entity.faction == Foes.turned_faction()
      assert Faction.units_hostile?(Map.put(player(), :type, :player), Unit.from_creature(c))
      assert c.ai.state == :combat and c.ai.target_guid == guid

      # Slaying him completes the kill objective (index 1).
      assert {:ok, :killed, _} = Instance.damage_creature(zone, jarrok, guid, 1_000_000)
      assert objective_updated?(@quest, 1)
    end

    defp objective_updated?(quest_id, index) do
      receive do
        {:sent, :server_quest_objective_update, data} ->
          {:ok, q, r} = PacketReader.read_bits(PacketReader.new(data), 15)
          {:ok, i, _} = PacketReader.read_uint32(r)
          if {q, i} == {quest_id, index}, do: true, else: objective_updated?(quest_id, index)
      after
        1_000 -> false
      end
    end
  end
end
