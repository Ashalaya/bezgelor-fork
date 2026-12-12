defmodule BezgelorWorld.Zone.SimCorePadsTest do
  @moduledoc """
  Reports 1672, 712 and 1811 ("Sim Core: Marvelous Mimicry", 8833, Illium) and 1640 ("Sim Core: A Remarkable
  Discovery", 8834, Thayd): the entrance pad of Sim Core A-01 (and of H-01) did nothing; "nothing is happen if i
  stay on it, jump on it, ride on it" (report 1672, the player on the pad at (-2751.9, -866.8, -1184.4), on step
  15865 "Report to Holotechnician Ango inside Sim Core A-01").

  The client's directions to every place inside Sim Core A-01 (QuestDirection 898-901, 910) list the Sim Core
  (WorldZone 2530) and then WorldLocation2 38350, the way in for a player anywhere else, which stands on the captured
  "Generic Transimulation Core Entrance Teleporter" (Creature2 47375): the door. The pad inside is WorldLocation2
  38341 (zone 2530): A-01 has no WorldZone exit marker, and 38341 stands where the exit markers of Sim Core N-12,
  G-33 and W-28 stand in their rooms (37.7 units along +z from the room's hub unit). `tools/teleporters/generate.py`,
  rule `sim_core_pads`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.Instance

  # Where the player of report 1672 stood: on the pad, on the door marker WorldLocation2 38350.
  @report_1672 {-2751.9, -866.8, -1184.4}
  # A step off the pad, outside its trigger (radius 4), the way a player walks onto it.
  @beside {-2760.0, -866.8, -1184.0}
  # WorldLocation2 38341 (Sim Core A-01), the pad inside: where the player lands.
  @a01_inside {-2746.401, -953.09, -1155.387}

  describe "Sim Core A-01 (reports 1672, 712, 1811)" do
    setup do
      id = 70_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      # The reporter's state: the first step done, "Report to Holotechnician Ango inside Sim Core A-01" open.
      MemoryStore.save_quest(id, %{
        id: 8833,
        state: 1,
        flags: 2,
        objectives: [1, 0, 0, 0, 0],
        reset: nil
      })

      zone = start_zone(world_id: 22, instance_id: 800_000 + System.unique_integer([:positive]))
      {:ok, id: id, zone: zone}
    end

    test "stepping onto the entrance pad carries the player into Sim Core A-01", %{
      id: id,
      zone: zone
    } do
      guid =
        enter(zone, connection(),
          id: id,
          position: @beside,
          character: [level: 15],
          health: 10_000
        )

      collect_packets(200)

      Instance.player_moved(zone, guid, offset(@beside, -2.0), nil)
      _ = Instance.info(zone)
      refute_received {:teleport_to, _}

      Instance.player_moved(zone, guid, @report_1672, nil)

      assert_receive {:teleport_to, location}, 3_000

      assert location.position == @a01_inside,
             "carried to #{inspect(location.position)} instead of the pad inside Sim Core A-01"

      assert location.world_id == 22
      assert location.world_zone == 2530
    end
  end

  describe "the data" do
    test "the A-01 door leads from WorldLocation2 38350 to 38341 in zone 2530, and back out" do
      door = Teleporters.get("wl38350-wl38341:in")
      assert door, "no pad from the A-01 door (WorldLocation2 38350)"
      assert door.rule == "sim_core_pads" and door.provenance == "derived"
      assert 8833 in door.quests and 9150 in door.quests
      assert door.world_id == 22 and door.to.world_id == 22
      assert door.to.world_zone == 2530
      assert door.to.position == @a01_inside

      {:ok, marker} = BezgelorProtocol.Teleport.world_location(38_341)
      assert close?(marker.position, @a01_inside, 0.01)

      # The room the step sends the player to: Ango's direction marker (QuestDirection 898, WorldLocation2 38345)
      # is 27 units from the pad inside.
      {:ok, ango} = BezgelorProtocol.Teleport.world_location(38_345)
      assert close?(ango.position, @a01_inside, 30.0)

      pads = Teleporters.for_world(22)
      {nil, state} = Teleporters.step(pads, @beside, nil)
      assert {%{id: "wl38350-wl38341:in"}, _} = Teleporters.step(pads, @report_1672, state)

      # Arriving does not bounce; walking off the pad inside and back on carries the player out, onto the door marker.
      {nil, state} = Teleporters.step(pads, @a01_inside, nil)
      {nil, state} = Teleporters.step(pads, offset(@a01_inside, 10.0), state)
      assert {%{id: "wl38350-wl38341:out"} = out, _} = Teleporters.step(pads, @a01_inside, state)
      {:ok, door_marker} = BezgelorProtocol.Teleport.world_location(38_350)
      assert close?(out.to.position, door_marker.position, 0.01)
    end

    # Report 1640: the same pad unit at Thayd's East Gate (WorldLocation2 38338, QuestDirection 815, 816, 896, 897,
    # 911) into Sim Core H-01 (WorldZone 2529, no exit marker; WorldLocation2 38339 is its pad inside).
    test "the H-01 door leads from WorldLocation2 38338 to 38339 in zone 2529, and back out (report 1640)" do
      door = Teleporters.get("wl38338-wl38339:in")
      assert door, "no pad from the H-01 door (WorldLocation2 38338)"
      assert door.rule == "sim_core_pads" and door.provenance == "derived"
      assert 8834 in door.quests
      assert door.world_id == 51 and door.to.world_zone == 2529

      {:ok, outside} = BezgelorProtocol.Teleport.world_location(38_338)
      {:ok, inside} = BezgelorProtocol.Teleport.world_location(38_339)
      assert close?(door.to.position, inside.position, 0.01)

      pads = Teleporters.for_world(51)
      {nil, state} = Teleporters.step(pads, offset(outside.position, 10.0), nil)
      assert {%{id: "wl38338-wl38339:in"}, _} = Teleporters.step(pads, outside.position, state)
      assert Teleporters.get(door.reverse).to_marker == 38_338
    end

    test "every captured Sim Core entrance pad with a room to lead into leads into its Sim Core" do
      for {id, world, zone} <- [
            {"wl38350-wl38341:in", 22, 2530},
            {"wl38338-wl38339:in", 51, 2529},
            {"wl41717-wl41718:in", 1061, 2537},
            {"wl38355-wl38356:in", 51, 2534},
            {"wl41154-wl38357:in", 22, 2536},
            {"wl38354-wl38353:in", 51, 2532}
          ] do
        door = Teleporters.get(id)
        assert door, "no Sim Core pad #{id}"
        assert door.world_id == world and door.to.world_zone == zone, id
        assert Teleporters.get(door.reverse).reverse == id
      end
    end

    # Control: Sim Core N-12's door, paired by rule `quest_direction` before this change, is exactly as it was.
    test "Sim Core N-12's door is unchanged" do
      door = Teleporters.get("wl38354-wl38353:in")
      back = Teleporters.get("wl38354-wl38353:out")
      assert door.rule == "quest_direction" and back.rule == "quest_direction"
      assert door.position == {3312.912, -928.723, -895.484}
      assert door.to.position == {3313.764, -1018.074, -869.616}
      assert door.to.world_zone == 2532
      assert back.to.position == {3312.925, -928.112, -895.638}
      assert door.quests == [9745] and back.quests == [9745]
    end
  end

  defp offset({x, y, z}, d), do: {x + d, y, z}

  defp close?({x1, y1, z1}, {x2, y2, z2}, d),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2)) <= d
end
