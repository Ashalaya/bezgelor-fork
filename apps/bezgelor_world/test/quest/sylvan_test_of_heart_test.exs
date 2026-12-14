defmodule BezgelorWorld.Quest.SylvanTestOfHeartTest do
  @moduledoc """
  "Sylvan Test of Heart" (7025): after "deliver the Primal Life Energy" (12891, count 10) come two hidden,
  required steps with no text, 12833 and 12834 (count 5 each), whose `data` read as TargetGroups of Junction
  Zeta units far from the Sylvan Glade. Delivering did the shown step and the quest never completed (player
  reports 1952 and 1953). Read as the two root tallies of the delivery: they are done with it.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 7025
  # WorldLocation2 25522, the Elder Wisdom Tree's roots.
  @roots {2816.696, -883.84, -2521.158}

  defp deliver do
    player = %{
      character: %{id: nil, level: 9},
      quests: QuestLog.new([%{id: @quest, state: 1, objectives: [1, 1, 0, 0, 0]}]),
      guid: 1
    }

    # (two moves: one move credits at most 8 of the delivery's 10)
    {player, _out} = PlayerQuests.moved(player, 51, @roots)
    {player, _out} = PlayerQuests.moved(player, 51, @roots)
    quest(player)
  end

  defp quest(player), do: Enum.find(QuestLog.active(player.quests), &(&1.id == @quest))

  test "delivering at the roots achieves the quest" do
    assert %{state: 2, objectives: [1, 1, 10, 5, 5]} = deliver()
  end

  # GitHub #1092 (reports 1952 and 1953, filed on a build before the tallies above): the whole quest
  # after the talk with Yaenna, through the normal moves. "Jump through Primal Life Energy" (12888) has no
  # unit to use (no `data`, no TargetGroup) and is done at its marker, WorldLocation2 25910 (radius 10);
  # then the delivery at the two root markers.
  @energy {2799.959, -882.095, -2524.604}
  @second_roots {2813.123, -883.068, -2468.413}

  test "after the talk with Yaenna, collecting and delivering the energy achieves the quest" do
    player = %{
      character: %{id: nil, level: 10},
      quests: QuestLog.new([%{id: @quest, state: 1, objectives: [1, 0, 0, 0, 0]}]),
      guid: 1
    }

    {player, _out} = PlayerQuests.moved(player, 51, @energy)
    assert %{state: 1, objectives: [1, 1 | _]} = quest(player)

    {player, _out} = PlayerQuests.moved(player, 51, @roots)
    {player, _out} = PlayerQuests.moved(player, 51, @second_roots)
    assert %{state: 2, objectives: [1, 1, 10, 5, 5]} = quest(player)
  end

  test "switched off, the two hidden steps stay open" do
    Application.put_env(:bezgelor_world, :sylvan_heart_tallies, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :sylvan_heart_tallies) end)
    assert %{state: 1, objectives: [1, 1, _, 0, 0]} = deliver()
  end
end
