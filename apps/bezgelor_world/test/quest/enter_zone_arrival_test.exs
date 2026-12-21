defmodule BezgelorWorld.Quest.EnterZoneArrivalTest do
  @moduledoc """
  EnterZone (QuestObjectiveType 17) is credited on arrival in the WorldZone its `data` names, not
  at its map marker when the marker is the way there (owner report 2026-10-21: Support Training
  10037 credited "Use the teleporter in Bloodfire Village to enter the Combat Training Room",
  QuestObjective 19137, while the player stood at the teleporter in Deradune; `data` is WorldZone
  4820, the room in world 3406). The marker still counts for an EnterZone whose `data` names no
  WorldZone. Run in a Deradune (22) zone instance with the client data.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @character_id 4381

  # Bloodfire Village, Deradune: WorldLocation2 50307 (radius 3) is 19137's marker, on the
  # Dominion Tanking teleporter; where `/c tp quest 10037` put the owner, 6 units from it.
  @at_marker {-5629.34, -982.01, -870.08}
  @tp_quest {-5634.71, -982.09, -867.04}

  setup do
    instance_id = 900 + rem(System.unique_integer([:positive]), 90_000)
    zone = {22, instance_id}
    {:ok, _} = InstanceSupervisor.start_instance(22, instance_id, %{id: 22, name: "Deradune"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(22, instance_id)
      MemoryStore.reset(@character_id)
    end)

    {:ok, zone: zone}
  end

  describe "the rule" do
    test "19137's marker is the teleporter in Deradune and its data the room it leads to" do
      {:ok, info} = Info.get(10_037)
      o = Enum.find(info.objectives, &(&1.id == 19_137))

      assert o.type == 17 and o.data == 4820 and o.locations == [50_307]
      assert {:ok, %{worldId: 22, worldZoneId: 484}} = Store.get_world_location(50_307)
      assert ObjectiveRules.destination_zone(o) == 4820
      refute ObjectiveRules.location_objective?(o)
    end

    test "every EnterZone whose data is a WorldZone is done by arriving there, the taxis' among them" do
      # "Use the Taxi Kiosk in Gallow to fly to Thayd" (7669): the marker in Gallow, data 122 Thayd.
      {:ok, info} = Info.get(5272)
      taxi = Enum.find(info.objectives, &(&1.id == 7669))
      assert ObjectiveRules.destination_zone(taxi) == 122
      refute ObjectiveRules.location_objective?(taxi)

      # Not a location objective anywhere: no EnterZone with a WorldZone is credited by a marker.
      rows = for o <- Store.list(:quest_objectives), Map.get(o, :type) == 17, do: o
      assert length(rows) > 150

      for row <- rows, zone = ObjectiveRules.destination_zone(objective(row)), zone != nil do
        refute ObjectiveRules.location_objective?(objective(row)), "QuestObjective #{row.id}"
      end
    end

    test "an EnterZone whose data names no WorldZone keeps its marker" do
      o = %{type: 17, data: 0, locations: [50_307], target_group: 0}
      assert ObjectiveRules.destination_zone(o) == nil
      assert ObjectiveRules.location_objective?(o)
    end
  end

  describe "in a zone" do
    test "walking to the teleporter's marker gives no credit; entering the room does", %{
      zone: zone
    } do
      seed(10_037, [0, 0, 0])
      guid = enter(zone, @tp_quest)
      Instance.zone_entered(zone, guid, 484)

      Instance.player_moved(zone, guid, @at_marker, nil)
      Instance.player_moved(zone, guid, @tp_quest, nil)
      Instance.player_moved(zone, guid, @at_marker, nil)
      refute_objective_update(10_037)
      assert objectives(10_037) == [0, 0, 0]

      # The room (WorldZone 4820, inside 4818): what the client reports when it arrives.
      Instance.zone_entered(zone, guid, 4820)

      assert %{quest_id: 10_037, index: 0, completed: 1} =
               receive_packet(:server_quest_objective_update)

      assert hd(objectives(10_037)) == 1
    end

    test "a player already in the zone an EnterZone names is credited at its next move", %{
      zone: zone
    } do
      # "Expedition: The Steady Traveler" (6426): "Use the transport ship to reach the Steady
      # Traveler", data WorldZone 1582 (Asteroid Surface); its markers are at the docks. Taken
      # while on the Asteroid Surface already, it is done at the next move. (Taken at its giver.)
      giver_near(zone, 6426, @tp_quest)
      guid = enter(zone, @tp_quest)
      Instance.zone_entered(zone, guid, 1582)
      Instance.quest_accept(zone, guid, 6426)
      assert_receive {:sent, :server_quest_state_change, _}, 5_000
      refute_objective_update(6426)
      assert objectives(6426) == [0]

      Instance.player_moved(zone, guid, {-5634.0, -982.0, -867.0}, nil)

      assert %{quest_id: 6426, index: 0, completed: 1} =
               receive_packet(:server_quest_objective_update)
    end

    test "being in another zone does not count", %{zone: zone} do
      giver_near(zone, 6426, @tp_quest)
      guid = enter(zone, @tp_quest)
      Instance.zone_entered(zone, guid, 484)
      Instance.quest_accept(zone, guid, 6426)
      assert_receive {:sent, :server_quest_state_change, _}, 5_000

      Instance.player_moved(zone, guid, {-5634.0, -982.0, -867.0}, nil)
      refute_objective_update(6426)
    end
  end

  defp objective(row) do
    %{
      id: row.id,
      type: row.type,
      data: Map.get(row, :data, 0),
      flags: Map.get(row, :flags, 0),
      target_group: Map.get(row, :targetGroupIdRewardPane, 0),
      locations:
        for(
          key <- [
            :worldLocationsIdIndicator00,
            :worldLocationsIdIndicator01,
            :worldLocationsIdIndicator02,
            :worldLocationsIdIndicator03
          ],
          id = Map.get(row, key, 0),
          id != 0,
          do: id
        )
    }
  end

  defp enter(zone, position) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Zala",
      level: 13,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 2000,
      max_health: 2000
    }

    character = %{
      id: @character_id,
      class: 5,
      race: 5,
      level: 13,
      total_xp: 30_000,
      faction_id: 166
    }

    :ok = Instance.enter(zone, player, character, fake_connection())
    EntityId.player(@character_id)
  end

  # A quest giver of `quest_id` standing at `position`, so the accept sees it.
  defp giver_near(zone, quest_id, position) do
    [giver | _] = BezgelorWorld.Quest.Relations.givers(quest_id)
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        Map.put(c, :entity, %{c.entity | creature_id: giver, position: position})
      end)
  end

  defp seed(quest_id, objectives, state \\ 1),
    do:
      MemoryStore.save_quest(@character_id, %{
        id: quest_id,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp objectives(quest_id) do
    case @character_id |> MemoryStore.dump() |> get_in([:quests, quest_id]) do
      %{objectives: objectives} -> objectives
      _ -> nil
    end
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

  defp refute_objective_update(quest_id) do
    receive do
      {:sent, :server_quest_objective_update, data} ->
        %{quest_id: id} = update = decode(data)

        if id == quest_id,
          do: flunk("unexpected objective update #{inspect(update)}"),
          else: refute_objective_update(quest_id)
    after
      500 -> :ok
    end
  end

  defp receive_packet(opcode, timeout \\ 2_000) do
    assert_receive {:sent, ^opcode, data}, timeout
    if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data))
    decode(data)
  end

  defp decode(data) do
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, completed, _} = PacketReader.read_uint32(r)
    %{quest_id: quest_id, index: index, completed: completed}
  end
end
