defmodule BezgelorWorld.Quest.EscortHandInReceiverTest do
  @moduledoc """
  Player reports 1014 and 1235 ("Deciphering the Unknown", 6878, Dominion, Ellevar): with the escort done and the
  Recombination Complex entered (the quest achieved), the hand-in marker points inside the complex, and Calidor
  Antevian, who takes the quest, is not there. Both reporters stood on the marker.

  Client data: Quest2 6878's receiver location is WorldLocation2 25375, in WorldZone 1696 inside the complex, and
  QuestDirection 187 (the quest's completion direction) sends a player in zone 406 there. Calidor (32509) is the
  quest's only receiver. The capture has him once, at the excavation on the surface, 112 m from the hand-in and
  111 m above it. His escort (objective 12598, Spline2 9681) ends at the complex's door, 154 m from the hand-in.

  `tools/designed_spawns/generate.py` places a receiver at a quest's receiver location when none stands within
  50 m of it, but an escort quest kept the 200 m view test, on the reading that the escorted unit walks to the
  hand-in itself (562164296). That reading holds only when the walk ends at the hand-in. For 6878 it ends at the
  door, so the hand-in gets its receiver like any other quest.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Escorts

  @deciphering 6878
  @escort 12_598
  @calidor 32_509
  @hand_in 25_375
  @complex_inside 1696
  @marker_range 50.0

  test "the data: 6878 is handed in inside the complex, and Calidor's walk ends outside it" do
    {:ok, quest} = Store.get_quest(@deciphering)

    assert (Map.get(quest, :WorldLocation2IdReceiver) || Map.get(quest, :worldLocation2IdReceiver)) == @hand_in

    {:ok, wl} = Store.get(:world_locations, @hand_in)
    assert wl.worldId == 22
    assert wl.worldZoneId == @complex_inside

    {:ok, route} = Escorts.route(@escort)
    assert route.creature_id == @calidor
    assert dist(List.last(route.points), location(@hand_in)) > @marker_range

    {:ok, %{creature_spawns: captured}} = Store.get_creature_spawns(22)
    calidors = for s <- captured, s.creature_id == @calidor, do: List.to_tuple(s.position)
    assert calidors != []
    assert Enum.all?(calidors, &(dist(&1, location(@hand_in)) > @marker_range))
  end

  test "Calidor stands at 6878's hand-in inside the complex (reports 1014, 1235)" do
    at = location(@hand_in)

    here =
      for s <- DesignedSpawns.for_world(22),
          s.creature_id == @calidor,
          s.quest_id == @deciphering,
          dist(List.to_tuple(s.position), at) <= 10.0,
          do: s

    assert [calidor] = here, "no Calidor Antevian within 10 m of 6878's receiver location #{@hand_in}"
    assert calidor.area_id == @complex_inside
  end

  test "control: the receivers designed for escort quests are 6878's and those the escorts already had" do
    # An escort whose walk ends at its hand-in (5014, 5101, 9087, 9170) keeps the 200 m test and gets no standing
    # copy; 5014's, 5101's and 8816's receivers were placed before (no receiver of theirs stood anywhere).
    escort_quests = [4526, 4749, 4762, 4945, 5014, 5101, 6588, 6805, 6878, 6997, 7006, 7055, 8816] ++
                      [9087, 9170, 9898, 9899, 9900, 9902, 9903, 9904]

    receivers =
      for {_world, spawns} <- DesignedSpawns.all(),
          s <- spawns,
          s.quest_id in escort_quests,
          String.starts_with?(s.label || "", "quest #{s.quest_id} receiver location"),
          do: {s.quest_id, s.creature_id}

    assert Enum.sort(receivers) == [{5014, 19_728}, {5101, 20_395}, {6878, @calidor}, {8816, 46_923}]
  end

  test "control: Calidor's receivers at the hand-ins of 6880 and 6881 are unchanged" do
    for {quest, loc} <- [{6880, 25_387}, {6881, 25_496}] do
      assert Enum.any?(
               DesignedSpawns.for_world(22),
               &(&1.creature_id == @calidor and &1.quest_id == quest and
                   dist(List.to_tuple(&1.position), location(loc)) <= 1.0)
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
