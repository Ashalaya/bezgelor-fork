defmodule BezgelorWorld.Quest.CrackingTheCodeTest do
  @moduledoc """
  "Cracking the Code" (6269, GitHub #972): after "Hack the Communications Relay" (9570, SucceedCSI on Creature2
  27996, activate spell 32662) comes 9998, "Listen to the Exile communique": ActivateEntity, `data` 0, TargetGroup
  8873 = the same relay. The relay has no second activate spell, an ActivateEntity step gives the client no
  prompt of its own, and the step stayed at 0/1 for every player (production: the one character holding the quest
  had 9570 done and 9998 at 0). Read as the message the hacked relay plays: done with the hack.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 6269
  @relay 27_996

  defp player(objectives) do
    %{
      character: %{id: nil, level: 33, race: 1, class: 1, faction_id: 166},
      quests:
        QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}]),
      guid: 1
    }
  end

  defp hack(objectives) do
    {player, _out} = PlayerQuests.activated(player(objectives), @relay, {:unit, 7001}, nil)
    Enum.find(QuestLog.active(player.quests), &(&1.id == @quest))
  end

  test "hacking the relay also plays the communique, and the quest is achieved" do
    assert %{state: 2, objectives: [1, 1, 1]} = hack([1, 0, 0])
  end

  test "another unit's activation moves nothing" do
    assert %{objectives: [1, 0, 0]} = hack_other_unit([1, 0, 0])
  end

  test "switched off, the communique step stays open" do
    Application.put_env(:bezgelor_world, :exile_communique_heard, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :exile_communique_heard) end)
    assert %{state: 1, objectives: [1, 1, 0]} = hack([1, 0, 0])
  end

  defp hack_other_unit(objectives) do
    {player, _out} = PlayerQuests.activated(player(objectives), 11_063, {:unit, 7002}, nil)
    Enum.find(QuestLog.active(player.quests), &(&1.id == @quest))
  end
end
