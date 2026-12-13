defmodule BezgelorWorld.Quest.SomethingOldMapStepTest do
  @moduledoc """
  Something Old, New, Eldan, and Blue (5546, Whitevale, Wigwalli Village): report 2264 (GitHub 1599), "after the map step
  is completed by interacting with Treasure Hunter Ram, the quest stops working". Production held 11 accepted copies at
  [1, 0, 0, 0, 0, 0] and no completion.

  "Get the Old Lopp Map from Treasure Hunter Ram" (8211) is a TalkTo of Ram (24362). Behind it stands a hidden step
  (flags 0x108) with no text of its own, 8340: a VirtualCollect of virtual item 287 (the Old Lopp Map) whose TargetGroup
  4134 holds only Ram. Talking to Ram credited 8211; a VirtualCollect counted only a kill or a use, so 8340 never moved
  and the three steps after it (8319-8321, sequential) never opened.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 5546
  @ram 24_362
  @buyer 24_370

  defp info(objectives),
    do: %{
      character: %{id: nil, level: 28, race: 1, class: 1, faction_id: 166},
      quests:
        QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}])
    }

  defp progress(info),
    do:
      info.quests
      |> QuestLog.active()
      |> Enum.find(&(&1.id == @quest))
      |> Map.fetch!(:objectives)

  defp objective(id) do
    {:ok, q} = Info.get(@quest)
    Enum.find(q.objectives, &(&1.id == id))
  end

  test "talking to Ram does the hidden map step as well as the talk step" do
    assert ObjectiveRules.matches?(objective(8211), {:interact, @ram}, MapSet.new([4134]))
    assert ObjectiveRules.matches?(objective(8340), {:interact, @ram}, MapSet.new([4134]))
  end

  test "another unit's talk does not do it" do
    refute ObjectiveRules.matches?(objective(8340), {:interact, @buyer}, MapSet.new([4135]))
  end

  test "one talk with Ram moves both steps" do
    {info, _} = PlayerQuests.interacted(info([0, 0, 0, 0, 0, 0]), @ram)
    assert progress(info) == [1, 1, 0, 0, 0, 0]
  end

  test "a player stuck at [1, 0, ...] is freed by talking to Ram again" do
    {info, _} = PlayerQuests.interacted(info([1, 0, 0, 0, 0, 0]), @ram)
    assert progress(info) == [1, 1, 0, 0, 0, 0]
  end
end
