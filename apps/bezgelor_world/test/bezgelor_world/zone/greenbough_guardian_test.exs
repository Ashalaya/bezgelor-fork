defmodule BezgelorWorld.Zone.GreenboughGuardianTest do
  @moduledoc """
  Journey to Woodhaven (6805), reports 538, 591, 1187, 1616: the second Greenbough Guardian (Creature2 47728) is
  standing at Woodhaven before the player has called the first one and ridden it.

  Its Creature2 row has no visibility prerequisite and no quest of its own. The quest's third step, 11579 "Travel with the
  Greenbough Guardian to Woodhaven" (ActivateEntity, TargetGroup 7658 = 47728), comes after "Climb onto the Greenbough
  Guardian's back" (11578), and its designed spawn (`designed_spawns.json`, role activate) stood at the marker for every
  player at every time. The Guardian is now shown only while that third step is the player's current one, and until the quest is handed in (designed gate,
  `Zone.VisibilityGates`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.VisibilityGates

  @quest 6805
  @guardian 47_728

  defp log(objectives, state \\ 1),
    do: QuestLog.new([%{id: @quest, state: state, flags: 2, objectives: objectives, reset: nil}])

  defp zone, do: %{creatures: %{0 => %{entity: %{creature_id: @guardian}}}}

  defp hidden?(log),
    do: MapSet.member?(VisibilityGates.hidden(zone(), VisibilityGates.index(zone()), log), 0)

  test "the Guardian is not there for a player without the quest, or before the ride" do
    assert hidden?(QuestLog.new())
    assert hidden?(log([0, 0, 0]))
    assert hidden?(log([1, 0, 0]))
  end

  test "it is there once the player has climbed onto the first one, for the last step" do
    refute hidden?(log([1, 1, 0]))
  end

  test "it stays while the player rides it and until the quest is handed in" do
    # Climbing on credits the step (a ride counts as an activation): the unit under the rider must not vanish.
    refute hidden?(log([1, 1, 1], 2))
    assert hidden?(log([1, 1, 1], 3))
  end
end
