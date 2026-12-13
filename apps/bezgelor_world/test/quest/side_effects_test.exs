defmodule BezgelorWorld.Quest.SideEffectsTest do
  @moduledoc """
  GitHub #1958 (report 2547): "Side Effects" (7752) stopped once the researcher was subdued, handed over and
  the four Field Journal Pages collected: its last objective, 18062, is a hidden VirtualCollect of 4
  "Researcher Anton's Field Journal Notes" (VirtualItem 1060) with no TargetGroup, no marker and no text, so
  no unit could count it. It now finishes with the visible steps (`Info.undriven?/1`; designed,
  docs/design/designed-values.md, Quests).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 7752
  @journal_notes 18_062
  @page 48_500

  test "the hidden journal notes have nothing to drive them, so they follow the other steps" do
    for {quest, objective} <- [{7752, 18_062}, {8076, 18_061}] do
      {:ok, info} = Info.get(quest)
      notes = Enum.find(info.objectives, &(&1.id == objective))
      assert Info.hidden?(notes)
      refute Info.optional?(notes)
      assert Info.undriven?(notes)
    end
  end

  test "a VirtualCollect a unit hands over stays driven" do
    # "So, Ye Wanna Be a Pirate" 10587: the Pantaloons are looted from the Clothesline (21444).
    {:ok, info} = Info.get(10_587)
    looted = Enum.find(info.objectives, &(&1.id == 21_444))
    assert ObjectiveRules.looted?(looted)
    refute Info.undriven?(looted)
  end

  test "the last Field Journal Page finishes the quest" do
    info = quest_info([%{id: @quest, state: 1, objectives: [1, 1, 3, 0]}])
    {info, _out} = PlayerQuests.activated(info, @page, 77)

    assert progress(info) == [1, 1, 4, 4]
    assert [%{id: @quest, state: 2}] = QuestLog.active(info.quests)
  end

  test "the notes do not finish while a visible step is open" do
    info = quest_info([%{id: @quest, state: 1, objectives: [1, 0, 3, 0]}])
    {info, _out} = PlayerQuests.activated(info, @page, 77)

    assert Enum.at(progress(info), 3) == 0
    assert [%{id: @quest, state: 1}] = QuestLog.active(info.quests)
    _ = @journal_notes
  end

  defp quest_info(quests),
    do: %{character: %{id: nil, level: 39}, quests: QuestLog.new(quests), guid: 1}

  defp progress(info),
    do: info.quests |> QuestLog.active() |> Enum.find(&(&1.id == @quest)) |> Map.get(:objectives)
end
