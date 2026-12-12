defmodule BezgelorWorld.Quest.StickySituationTest do
  @moduledoc """
  "A Sticky Situation" (5101): "Locate the Trapped Exile Tank" (7536, EnterArea) was done only at its marker
  14837, a 1 m point 37 m north of where the stuck tank and its honey stand. A player who came from another side
  cleared the honey, never "located" the tank, and the escort (7305), which waits for the steps before it, never
  started (player reports 705, 1975).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 5101
  # Where report 1975 stood, beside the tank.
  @at_tank {4595.7, -877.7, -2134.9}

  defp walk(position) do
    player = %{
      character: %{id: nil, level: 14},
      quests: QuestLog.new([%{id: @quest, state: 1, objectives: [0, 1, 0]}]),
      guid: 1
    }

    {player, _out} = PlayerQuests.moved(player, 51, position)
    player.quests
  end

  defp objectives(log), do: Enum.find(QuestLog.active(log), &(&1.id == @quest)).objectives

  test "standing at the stuck tank locates it, and the escort can start" do
    log = walk(@at_tank)
    assert [1, 1, 0] = objectives(log)
    assert {:ok, route} = Escorts.route(7305)
    assert Escorts.ready?(log, route)
  end

  test "controls: the old marker still locates it; 200 m away does not" do
    assert [1 | _] = objectives(walk({4589.8, -878.3, -2090.0}))
    assert [0 | _] = objectives(walk({4595.7, -877.7, -2335.0}))
  end
end
