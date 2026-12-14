defmodule BezgelorWorld.Quest.SearchAndRescueHandInTest do
  @moduledoc """
  Player report 1719 ("Search and Rescue", 8129, Southern Grimvault): the last step is done at the end of the
  Ethereal Hollow, the quest is achieved, and nobody is there to take the hand-in. The reporter stood beside the
  Shivering Box (43117), the last step's unit.

  Client data: the quest's receiver is Micah Ferrystone (40921), its only receiver. Its receiver location,
  WorldLocation2 39350, is the cave's mouth (zone 2175, by the quest giver); every objective uses it as its map
  marker too. Its completion direction, QuestDirection 675, is also the direction of the last objective (14747,
  "Look for Micah in the core of the Ethereal Hollow"): its first entry, for a player in the core (zone 2695), leads
  to WorldLocation2 39790, where the Shivering Box stands (Micah's own display, hiding), and its last entry, for a
  player anywhere else, to the cave's mouth. The completed summary reads "You've reached the end of the Ethereal
  Hollow and found Micah shaken but alive."

  `tools/designed_spawns/generate.py` stood Micah only at the receiver location, 376 m from the core, out of the
  200 m in which a player sees units, so the turn-in at the core was refused (no receiver in view).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{MemoryStore, Relations}

  @quest 8129
  @micah 40_921
  @last_objective 14_747
  @completion_direction 675
  @mouth 39_350
  @core 39_790
  @grimvault 1061
  @report_spot {1378.9, -953.4, -49.7}

  test "the data: 8129's completion direction is its last step's, and leads into the core" do
    {:ok, quest} = Store.get_quest(@quest)
    assert Map.get(quest, :WorldLocation2IdReceiver) == @mouth
    assert Map.get(quest, :questDirectionIdCompletion) == @completion_direction
    assert Map.get(quest, :objective05) == @last_objective

    {:ok, objective} = Store.get(:quest_objectives, @last_objective)
    assert Map.get(objective, :questDirectionId) == @completion_direction

    assert Relations.receivers(@quest) == [@micah]
    assert dist(location(@core), location(@mouth)) > 200.0
    assert dist(location(@core), @report_spot) < 10.0
  end

  test "Micah stands in the core of the Ethereal Hollow, and still at the receiver location" do
    micahs =
      for s <- DesignedSpawns.for_world(@grimvault),
          s.creature_id == @micah,
          do: List.to_tuple(s.position)

    assert Enum.any?(micahs, &(dist(&1, location(@core)) <= 10.0)),
           "no Micah Ferrystone within 10 m of WorldLocation2 #{@core} (#{inspect(micahs)})"

    assert Enum.any?(micahs, &(dist(&1, location(@mouth)) <= 1.0))
  end

  describe "in the zone" do
    setup do
      id = 71_900 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 2,
        flags: 2,
        objectives: [1, 1, 1, 1, 1, 1],
        reset: nil
      })

      zone =
        start_zone(
          world_id: @grimvault,
          instance_id: 851_000 + System.unique_integer([:positive])
        )

      {:ok, id: id, zone: zone}
    end

    test "an Exile with 8129 achieved sees Micah at the core and hands the quest in", %{
      id: id,
      zone: zone
    } do
      guid =
        enter(zone, connection(),
          id: id,
          position: @report_spot,
          character: [level: 45, class: 4]
        )

      assert [_ | _] = creatures_of(zone, @micah, @report_spot, 200.0)

      refute Enum.any?(
               creatures_of(zone, @micah, @report_spot, 200.0),
               &MapSet.member?(Instance.hidden_units(zone, guid), &1.entity.guid)
             )

      Instance.quest_complete(zone, guid, @quest, 0, false)

      assert eventually(
               fn -> match?(%{state: 3}, get_in(MemoryStore.dump(id), [:quests, @quest])) end,
               5_000
             )
    end
  end

  defp location(id) do
    {:ok, wl} = Store.get(:world_locations, id)
    {wl.position0, wl.position1, wl.position2}
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))
end
