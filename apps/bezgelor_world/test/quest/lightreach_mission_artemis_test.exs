defmodule BezgelorWorld.Quest.LightreachMissionArtemisTest do
  @moduledoc """
  Player reports 221 and 263 ("Lightreach Mission", 6603, Ellevar): Artemis Zin is not at the spot the quest
  marker points to. Both players had 6603 accepted with "Help Artemis Zin" (objective 10268) at 0/1; the reporter
  of 263 stood 4 m from the objective's marker.

  Client data: objective 10268 is a CompleteQuest step (type 24) on "Mysteries from the Lake" (6609), whose only
  giver is Artemis Zin (30240, Creature2 questIdGiven). Its map marker, WorldLocation2 23723, is in Lightreach
  Mission. The quest's other two CompleteQuest steps mark where their sub-quest's giver stands, and the capture
  has each giver on the marker: Guardian Villos (6607, marker 23722) and Woodworker Lucus (6608, marker 23447).
  "Vigilance" (6604) sends the player to "speak with Artemis Zin in Lightreach Mission" at a marker 13 m from
  23723.

  The capture has Artemis Zin only at WorldLocation2 45329, the hand-in of "A Daring Escape" (5866), which she
  also receives: 127 m from 23723. `tools/designed_spawns/generate.py` placed no second Artemis at the marker,
  because she has a spawn in the world.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{MemoryStore, Relations}

  @quest 6603
  @help_artemis 10_268
  @sub_quest 6609
  @artemis 30_240
  @marker 23_723
  @arrival 45_329
  @ellevar 22
  @report_spot {-2488.1, -802.8, -3660.0}

  test "the data: 6603's step on 6609 is marked in Lightreach Mission, and its giver was captured elsewhere" do
    {:ok, quest} = Store.get_quest(@quest)
    assert Map.get(quest, :objective02) == @help_artemis

    {:ok, objective} = Store.get(:quest_objectives, @help_artemis)
    assert Map.get(objective, :type) == 24
    assert Map.get(objective, :data) == @sub_quest
    assert Map.get(objective, :worldLocationsIdIndicator00) == @marker

    assert Relations.givers(@sub_quest) == [@artemis]
    assert dist(location(@marker), @report_spot) < 5.0
    assert dist(location(@marker), location(@arrival)) > 100.0
  end

  test "Artemis Zin stands at the marker of 6603's step on 6609" do
    artemis =
      for s <- DesignedSpawns.for_world(@ellevar),
          s.creature_id == @artemis,
          do: List.to_tuple(s.position)

    assert Enum.any?(artemis, &(dist(&1, location(@marker)) <= 10.0)),
           "no Artemis Zin within 10 m of WorldLocation2 #{@marker} (#{inspect(artemis)})"
  end

  describe "in the zone" do
    setup do
      id = 72_400 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      for done <- [6602, 6811] do
        MemoryStore.save_quest(id, %{id: done, state: 3, flags: 0, objectives: [], reset: nil})
      end

      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [0, 0, 0],
        reset: nil
      })

      zone =
        start_zone(
          world_id: @ellevar,
          instance_id: 852_000 + System.unique_integer([:positive])
        )

      {:ok, id: id, zone: zone}
    end

    test "a Dominion player with 6603 sees Artemis Zin at the marker", %{id: id, zone: zone} do
      guid =
        enter(zone, connection(),
          id: id,
          position: @report_spot,
          character: [level: 8, class: 1, race: 1, faction_id: 166]
        )

      at_marker = creatures_of(zone, @artemis, location(@marker), 10.0)

      assert [_ | _] = at_marker,
             "no Artemis Zin within 10 m of WorldLocation2 #{@marker}"

      hidden = Instance.hidden_units(zone, guid)
      assert Enum.any?(at_marker, &(not MapSet.member?(hidden, &1.entity.guid)))
    end
  end

  defp location(id) do
    {:ok, wl} = Store.get(:world_locations, id)
    {wl.position0, wl.position1, wl.position2}
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))
end
