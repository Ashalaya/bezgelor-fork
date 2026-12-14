defmodule BezgelorWorld.Zone.SkywatchAttackersTest do
  @moduledoc """
  Skywatch Must Hold (4733, Galeras; GitHub #2153): "Fall back to Skywatch" (7835), then "Kill the Stormwing Falkrin and
  Murgh attacking Skywatch Outpost" (6538, index 1). Their designed spawns (Creature2 17359, 17361, 22312, 22313, 22318)
  stand inside the outpost; they were there for everyone. They are now shown only while the kill is the player's step.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.VisibilityGates

  @quest 4733
  @attackers [17_359, 17_361, 22_312, 22_313, 22_318]

  defp zone,
    do: %{creatures: Map.new(Enum.with_index(@attackers), fn {id, i} -> {i, %{entity: %{creature_id: id}}} end)}

  defp hidden(log), do: VisibilityGates.hidden(zone(), VisibilityGates.index(zone()), log)

  defp log(objectives, state \\ 1),
    do: QuestLog.new([%{id: @quest, state: state, flags: 2, objectives: objectives, reset: nil}])

  @all MapSet.new(0..4)

  test "without the quest, or with it done, nobody attacks Skywatch" do
    assert hidden(QuestLog.new()) == @all
    assert hidden(log([1, 6, 3], 2)) == @all
    assert hidden(log([1, 6, 3], 3)) == @all
  end

  test "they attack while the kill is the player's step" do
    assert hidden(log([1, 0, 0])) == MapSet.new()
    assert hidden(log([1, 3, 0])) == MapSet.new()
  end
end
