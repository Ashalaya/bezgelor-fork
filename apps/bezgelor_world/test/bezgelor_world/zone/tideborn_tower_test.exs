defmodule BezgelorWorld.Zone.TidebornTowerTest do
  @moduledoc """
  GitHub #996 (player reports 210, 222, 1219, 1220): in Knock Knock (6734, Ellevar) the tower door of
  Research Station Tideborn never opens, so the tower cannot be entered.

  The client's data puts the inside of the tower in a map of its own, World 2161 (Map/Q6734Micro, type 10, a
  quest micro-instance): the kill of Tideborn Cortex Prime (QuestObjective 10438) has its marker there
  (WorldLocation2 24571), and so does the quest's receiver (24691). The way in is the "Q6734 Outside
  Teleporter" (Creature2 59571), captured in Ellevar behind the tower door (30885) on the marker of "Enter the
  Eldan Tower" (26954), lit only while the player has the quest (Creature2 prerequisiteIdPriority00 13048:
  QuestState of 6734 not 0); the quest's teleport spell (Spell4 38374) lands on WorldLocation2 23754 inside.
  The door's only gate is its AnimState prerequisite (13048 too), with no activate spell. None of it was
  built: the door stayed unspawned (the map's prop, shut), the pad led nowhere, and the Cortex Prime and
  Corrigan were guessed into Ellevar beside the quest giver, behind the tower wall.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances, as: Data
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{InstanceHooks, PortalPads}

  @world 2161
  @door 30_885
  @outside_pad 59_571
  @inside_pad 34_604
  @cortex_prime 30_896
  @corrigan 31_899
  @lydia 30_160
  @door_at {-1985.105, -652.1262, -4169.002}
  @pad_at {-1981.014, -650.7975, -4177.219}

  test "world 2161 is a micro instance that starts where the quest's teleport spell lands" do
    doc = Data.for_world(@world)
    assert doc["slug"] == "research-station-tideborn"
    assert Data.validate(doc) == []
    assert Rules.kind(@world) == :micro
    assert Rules.instanced?(@world)

    # Spell4 38374 "Q6734 Teleport": a Teleport effect to WorldLocation2 23754 (world 2161, zone 1979).
    assert %{position: {x, y, z}, world_location_id: 23_754} = Data.start(doc)
    assert_in_delta x, -0.038, 0.001
    assert_in_delta y, 2.417, 0.001
    assert_in_delta z, -9.253, 0.001
  end

  test "the outside teleporter leads in without a dialog and the teleporter inside leads out" do
    assert {:ok, %{direction: :enter, world_id: @world, dialog: false}} =
             Instances.portal(@outside_pad)

    assert {:ok, %{direction: :exit}} = Instances.portal(@inside_pad)
  end

  test "both teleporters are walked into, not clicked" do
    assert PortalPads.walk_in?(@outside_pad)
    assert PortalPads.walk_in?(@inside_pad)
    refute PortalPads.clickable_portal?(@outside_pad)
    refute PortalPads.clickable_portal?(@inside_pad)
  end

  test "the outside teleporter is lit only for a player who has Knock Knock" do
    rule = PortalPads.lit_rule(@outside_pad)
    assert rule != nil
    refute PortalPads.lit?(rule, QuestLog.new([]))
    assert PortalPads.lit?(rule, QuestLog.new([%{id: 6734, state: 1, objectives: [1, 0]}]))
  end

  test "the tower holds the Cortex Prime, Corrigan and Lydia, at the quest's markers" do
    by_id =
      Data.for_world(@world)
      |> InstanceHooks.spawn_defs(:normal)
      |> Map.new(&{&1.creature_id, &1})

    # QuestObjective 10438 (kill 30896) at WorldLocation2 24571; Quest2 6734's receiver at 24691.
    assert [x, _, z] = by_id[@cortex_prime].position
    assert_in_delta x, -0.421, 0.01
    assert_in_delta z, -49.054, 0.01
    assert by_id[@cortex_prime].faction1 == 342

    assert [x, _, z] = by_id[@corrigan].position
    assert_in_delta x, 0.008, 0.01
    assert_in_delta z, -39.624, 0.01

    assert Map.has_key?(by_id, @lydia)
    assert Map.has_key?(by_id, @inside_pad)
  end

  test "Ellevar no longer has the quest's kill target and receiver guessed beside the giver" do
    ids = BezgelorWorld.DesignedSpawns.creature_ids(22)
    refute MapSet.member?(ids, @cortex_prime)
    refute MapSet.member?(ids, @corrigan)
  end

  describe "in Ellevar" do
    setup do
      id = 78_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone = start_zone(world_id: 22, instance_id: 880_000 + System.unique_integer([:positive]))
      {:ok, id: id, zone: zone}
    end

    test "the tower door stands open, and the lit teleporter behind it takes a player with the quest in",
         %{id: id, zone: zone} do
      MemoryStore.save_quest(id, %{id: 6734, state: 1, flags: 0, objectives: [1, 0], reset: nil})

      {x, y, z} = @pad_at

      guid =
        enter(zone, connection(),
          id: id,
          position: {x + 6.0, y, z},
          character: %{level: 12, faction_id: 166}
        )

      assert [%{entity: %{guid: door}} = unit] = creatures_of(zone, @door, @door_at, 1.0)
      assert unit.spawn_def[:active_prop_id] == 1_686_715
      assert Instance.get_creature(zone, door)[:door_open] == true

      assert [%{entity: %{guid: pad}}] = creatures_of(zone, @outside_pad, @pad_at, 1.0)

      Instance.player_moved(zone, guid, {x + 6.0, y + 0.25, z}, nil)
      refute_receive {:connection_message, {:use_portal, _}}, 200

      Instance.player_moved(zone, guid, @pad_at, nil)
      assert_receive {:connection_message, {:use_portal, ^pad}}, 3_000
    end

    test "the teleporter does nothing for a player without the quest", %{id: id, zone: zone} do
      {x, y, z} = @pad_at

      guid =
        enter(zone, connection(),
          id: id,
          position: {x + 6.0, y, z},
          character: %{level: 12, faction_id: 166}
        )

      Instance.player_moved(zone, guid, {x + 6.0, y + 0.25, z}, nil)
      Instance.player_moved(zone, guid, @pad_at, nil)
      refute_receive {:connection_message, {:use_portal, _}}, 500
    end
  end
end
