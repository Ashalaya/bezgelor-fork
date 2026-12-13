defmodule BezgelorWorld.Quest.BlueSparrowTransportTest do
  @moduledoc """
  "Transport to Blue Sparrow" (Exile quest 5346, Galeras): the objective is an EnterZone (17) for
  WorldZone 1157, the top-level zone of the Infestation shiphand (world 1232), whose map zone is
  1158 (the Blue Sparrow). The way in is the click on the transport (Creature2 22988, InstancePortal
  7, type 1), which the Infestation data lists as an entrance; the arrival the client reports as
  zone 1158 is inside 1157, so it credits the objective. The quest is handed in to Captain Tolben
  (71764), who stands at the start of the Infestation (instances/infestation.json): retail has
  nobody beside the giver in Galeras.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{PacketReader, WorldZone}
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PortalPads}

  @character_id 4382
  @galeras_door {5828.06, -861.45, -2291.71}

  setup do
    instance_id = 900 + rem(System.unique_integer([:positive]), 90_000)
    zone = {51, instance_id}
    {:ok, _} = InstanceSupervisor.start_instance(51, instance_id, %{id: 51, name: "Galeras"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(51, instance_id)
      MemoryStore.reset(@character_id)
    end)

    {:ok, zone: zone}
  end

  describe "the data" do
    test "the objective is an EnterZone for 1157, which the Blue Sparrow's zone 1158 is part of" do
      {:ok, info} = Info.get(5346)
      o = Enum.find(info.objectives, &(&1.id == 16_138))

      assert o.type == 17 and o.target_group == 8910
      assert ObjectiveRules.destination_zone(o) == 1157
      refute ObjectiveRules.location_objective?(o)
      assert 1157 in WorldZone.ancestors(1158)
    end

    test "the transport is a clickable portal that leads into the Infestation without a dialog" do
      assert PortalPads.clickable_portal?(22_988)
      refute PortalPads.walk_in?(22_988)

      assert {:ok, %{direction: :enter, world_id: 1232, creature_id: 22_988, type: 1}} =
               Instances.portal(22_988)
    end
  end

  describe "in a zone" do
    test "arriving in the Blue Sparrow (zone 1158) credits 'Use the transport ship'", %{zone: zone} do
      MemoryStore.save_quest(@character_id, %{
        id: 5346,
        state: 1,
        flags: 0,
        objectives: [0],
        reset: nil
      })

      guid = enter(zone, @galeras_door)
      Instance.zone_entered(zone, guid, 1158)

      assert_receive {:sent, :server_quest_objective_update, data}, 3_000
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, index, _} = PacketReader.read_uint32(r)
      assert quest_id == 5346 and index == 0
    end
  end

  defp enter(zone, position) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Zala",
      level: 17,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 2000,
      max_health: 2000
    }

    character = %{id: @character_id, class: 1, race: 1, level: 17, total_xp: 30_000, faction_id: 166}
    :ok = Instance.enter(zone, player, character, fake_connection())
    EntityId.player(@character_id)
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          _other -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end
end
