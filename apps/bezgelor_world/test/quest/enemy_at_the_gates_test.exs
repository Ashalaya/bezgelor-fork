defmodule BezgelorWorld.Quest.EnemyAtTheGatesTest do
  @moduledoc """
  "Enemy at the Gates" (6373, Dominion) and its Exile twin (6175), Wilderrun, GitHub #2104: "Challenge and
  Defeat Deathbringer Kala" (9774 / 9618) is followed by "Listen to Deathbringer Kala at the Everpool Sanctum"
  (17957 / 17953, ActivateEntity, TargetGroup 8820 = Kala 28167). Here the defeat is her death, so there was
  no one left to listen to: the kill that defeats her counts for both steps.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.PlayerQuests

  @kala 28_167

  defp player(quest, objectives) do
    %{character: %{id: nil, level: 45}, quests: QuestLog.new([%{id: quest, state: 1, objectives: objectives}]), guid: 1}
  end

  defp quest(player, id), do: Enum.find(QuestLog.active(player.quests), &(&1.id == id))

  test "killing Kala does the defeat and the listening, for both sides" do
    for {quest, before} <- [{6373, [1, 1, 1, 0, 0]}, {6175, [1, 1, 0, 0]}] do
      {after_kill, _out} = PlayerQuests.creature_killed(player(quest, before), @kala)
      done = List.duplicate(1, length(before))
      assert %{state: 2, objectives: ^done} = quest(after_kill, quest)
    end
  end

  test "before the defeat step is open, her kill counts for nothing" do
    {after_kill, _out} = PlayerQuests.creature_killed(player(6373, [1, 1, 0, 0, 0]), @kala)
    assert %{state: 1, objectives: [1, 1, 0, 0, 0]} = quest(after_kill, 6373)
  end

  test "another creature's kill does not do the listening" do
    {after_kill, _out} = PlayerQuests.creature_killed(player(6373, [1, 1, 1, 1, 0]), 28_166)
    assert %{state: 1, objectives: [1, 1, 1, 1, 0]} = quest(after_kill, 6373)
  end
end
