defmodule BezgelorWorld.Quest.PlaceholderDataTest do
  @moduledoc """
  Quest steps whose `data` is also the number of an unrelated Creature2 (a nameless "[PH]" creature, the test
  unit, a world event's quest giver): the designed spawns are the units the step's TargetGroup names, and
  using one counts (`PLACEHOLDER_DATA` in tools/designed_spawns/generate.py).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, Relations}

  @golden_jabbit 52_465
  @recording_panel 52_589
  @exile_captives [22_581, 22_875, 22_877, 23_377]

  setup_all do
    Relations.warm()
    :ok
  end

  defp objective(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    Enum.find(info.objectives, &(&1.id == objective_id))
  end

  defp near(creature_ids, world, location_id, radius) do
    {:ok, l} = Store.get_world_location(location_id)

    for s <- DesignedSpawns.for_world(world),
        s.creature_id in creature_ids,
        [x, y, z] = s.position,
        :math.sqrt((x - l.position0) ** 2 + (y - l.position1) ** 2 + (z - l.position2) ** 2) <=
          radius,
        do: s
  end

  defp counts?(objective, creature_id),
    do:
      ObjectiveRules.matches?(
        objective,
        {:activate, creature_id},
        Relations.target_groups(creature_id)
      )

  test "no designed spawn is the placeholder creature" do
    for {world, id, what} <- [
          {51, 1922, "a pile of mill parts in the Whistlewind Caverns (4985)"},
          {51, 2363, "Alyosh in Deadrock Prison (5386)"},
          {51, 4024, "a citizen of Gallow at the Grimhold Quarantine Zone (6901)"},
          {1061, 1, "the test unit in the Gilded Fields (8993)"},
          {1061, 7933, "an undertaker of Malgrave in the Nursery (9014)"}
        ],
        do: refute(id in DesignedSpawns.creature_ids(world), what)
  end

  test "Clean Room (8993): a Golden Jabbit of the Gilded Fields counts for following it" do
    step = objective(8993, 16_257)
    assert counts?(step, @golden_jabbit)
    refute counts?(step, @recording_panel)
    # marker 41377, 146.5 m wide; the jabbit of the step before stands 178 m from its centre
    assert length(near([@golden_jabbit], 1061, 41_377, 187.0)) == step.count
  end

  test "Science Without Bounds (9003): the Auric Gardens keep five jabbits of their own" do
    step = objective(9003, 16_514)
    assert counts?(step, @golden_jabbit)
    assert length(near([@golden_jabbit], 1061, 42_381, 41.0)) == step.count
  end

  test "From Genesis to Revelations (9014): the fifth recording panel stands in the fifth observation room" do
    step = objective(9014, 16_300)
    assert counts?(step, @recording_panel)
    assert [_] = near([@recording_panel], 1061, 41_455, 1.0)

    captured =
      for s <- Store.get_creature_spawns(1061) |> elem(1) |> Map.get(:creature_spawns),
          s.creature_id == @recording_panel,
          do: s

    assert length(captured) + 1 == step.count
  end

  test "Due Process (5386): six Exile Captives in Deadrock Prison" do
    assert length(near(@exile_captives, 51, 16_494, 20.0)) == objective(5386, 7942).count
  end

  test "The Reaper's Harvest (6901): escaping the blast is still done by being there" do
    assert ObjectiveRules.location_objective?(objective(6901, 12_933))
  end
end
