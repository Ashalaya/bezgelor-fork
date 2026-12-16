defmodule BezgelorWorld.Quest.SideEffectsTest do
  @moduledoc """
  GitHub #1958 (report 2547): "Side Effects" (7752) stopped once the researcher was subdued, handed over and
  the four Field Journal Pages collected: its last objective, 18062, is a hidden VirtualCollect of 4
  "Researcher Anton's Field Journal Notes" (VirtualItem 1060) with no TargetGroup, no marker and no text.
  With #878 the pages Jabbithole recorded for the quest (48500) count the notes too. A hidden VirtualCollect
  with no source at all, not even a Jabbithole unit, finishes with the visible steps (`Info.undriven?/1`;
  designed, docs/design/designed-values.md, Quests).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 7752
  @journal_notes 18_062
  @page 48_500

  test "the hidden journal notes count the Field Journal Pages and also finish with the visible steps (#878, #2010)" do
    for {quest, objective} <- [{7752, 18_062}, {8076, 18_061}] do
      {:ok, info} = Info.get(quest)
      notes = Enum.find(info.objectives, &(&1.id == objective))
      assert Info.hidden?(notes)
      refute Info.optional?(notes)
      assert @page in ObjectiveRules.virtual_collect_reference(notes).use
      # #2010 read the pages as a source, which made this "driven". The unitless rule (it names no unit, has no
      # group, marker or text) keeps it finishing with the visible steps too, so it completes whether or not
      # the pages credit it; a driven reading would strand it if they did not.
      assert Info.undriven?(notes)
    end
  end

  test "a hidden VirtualCollect with no source at all follows the other steps: Lifecaller Initiation's staff" do
    # 6369, objective 14698 "Makes the Staff": VirtualItem 552, no TargetGroup, marker, text unit, loot or
    # Jabbithole unit; the quest's other steps forge the staff.
    {:ok, info} = Info.get(6369)
    staff = Enum.find(info.objectives, &(&1.id == 14_698))
    assert Info.hidden?(staff)
    refute Info.optional?(staff)
    assert ObjectiveRules.virtual_collect_reference(staff) == %{kill: [], use: []}
    assert Info.undriven?(staff)
  end

  test "a VirtualCollect a unit hands over stays driven" do
    # "So, Ye Wanna Be a Pirate" 10587: the Pantaloons are looted from the Clothesline (21444).
    {:ok, info} = Info.get(10_587)
    looted = Enum.find(info.objectives, &(&1.id == 21_444))
    assert ObjectiveRules.looted?(looted)
    refute Info.undriven?(looted)
  end

  test "the last Field Journal Page finishes Side Effects: the page and the note count together" do
    info = quest_info([%{id: @quest, state: 1, objectives: [1, 1, 3, 3]}])
    {info, _out} = PlayerQuests.activated(info, @page, 77)

    assert progress(info) == [1, 1, 4, 4]
    assert [%{id: @quest, state: 2}] = QuestLog.active(info.quests)
    _ = @journal_notes
  end

  defp quest_info(quests),
    do: %{character: %{id: nil, level: 39}, quests: QuestLog.new(quests), guid: 1}

  defp progress(info),
    do: info.quests |> QuestLog.active() |> Enum.find(&(&1.id == @quest)) |> Map.get(:objectives)
end
