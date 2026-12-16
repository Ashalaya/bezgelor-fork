defmodule BezgelorWorld.Quest.HiddenVirtualCollectTest do
  @moduledoc """
  A hidden VirtualCollect (32) with no TargetGroup, no text and no unit the client ties to it is a hidden
  objective nothing drives: `data` is a virtual item, not a unit. It completes with the quest's other objectives
  (`BezgelorWorld.Quest.Info.undriven?/1`), as a hidden objective with no `data` does.

  "Side Effects" (Dominion 7752, GitHub 1958): after "Subdue", "Hand over" and the four Field Journal Pages
  (15932, ActivateTargetGroupChecklist, TargetGroup 6813 = Field Journal Page 48500), objective 18062 (VirtualCollect,
  flags 0x108, virtual item 1060 "Researcher Anton's Field Journal Notes", count 4, TargetGroup 0, no text) stayed at
  0/4 and the quest was never Achieved.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @virtual_collect 32
  @field_journal_page 48_500

  defp objective(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    Enum.find(info.objectives, &(&1.id == objective_id))
  end

  defp quest_info(quests),
    do: %{character: %{id: nil, level: 40}, guid: 1, quests: QuestLog.new(quests)}

  defp states(out) do
    for {:player, :server_quest_state_change, data} <- out do
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, state, _} = PacketReader.read_uint32(r)
      {quest_id, state}
    end
  end

  defp quest_id(row), do: Map.get(row, :id) || Map.get(row, :ID)

  describe "Side Effects (7752)" do
    test "18062 is a hidden, required VirtualCollect that names no unit" do
      o = objective(7752, 18_062)
      assert o.type == @virtual_collect and o.data == 1060 and o.count == 4
      assert o.target_group == 0 and o.locations == []
      assert Info.hidden?(o) and not Info.optional?(o)
      assert ObjectiveRules.virtual_collect_text_units(o) == []
      tied = for {_creature, ids} <- ObjectiveRules.anim_stand_ins(), id <- ids, do: id
      refute 18_062 in tied

      assert Info.undriven?(o)
    end

    test "the last Field Journal Page completes 18062 and achieves the quest" do
      info = quest_info([%{id: 7752, state: 1, flags: 2, objectives: [1, 1, 3, 0], reset: nil}])

      {info, out} = PlayerQuests.activated(info, @field_journal_page, 1_073_816_201, 3)

      quest = info.quests |> QuestLog.active() |> Enum.find(&(&1.id == 7752))
      assert quest.objectives == [1, 1, 4, 4]
      assert quest.state == QuestLog.state(:achieved)
      assert {7752, QuestLog.state(:achieved)} in states(out)
    end

    test "18062 does not complete while a visible step is open" do
      info = quest_info([%{id: 7752, state: 1, flags: 2, objectives: [1, 1, 2, 0], reset: nil}])

      {info, _out} = PlayerQuests.activated(info, @field_journal_page, 1_073_816_201, 2)

      # The page counts the note too: Jabbithole recorded the page for it (PR #878, read as a source by PR #2010).
      quest = info.quests |> QuestLog.active() |> Enum.find(&(&1.id == 7752))
      assert quest.objectives == [1, 1, 3, 1]
      assert quest.state == QuestLog.state(:accepted)
    end
  end

  # The required rows of the shape: Lucido's Last Nap 7148 (13426), Scrolls of Flamedancer Lore 7380 (the
  # "Comm Only" tallies 13839-13842), Lifecaller Initiation 6369 (14698), Refrigerator Raiders 8025/8848, Absence
  # Makes the Parts Grow Fonder 9149/9161, Side Effects 7752/8076 and All Broke Up 9958 (19001).
  test "the shape holds fifteen required rows" do
    rows =
      for q <- Store.list(:quests),
          {:ok, info} <- [Info.get(quest_id(q))],
          o <- info.objectives,
          o.type == @virtual_collect and Info.undriven?(o) and not Info.optional?(o),
          do: o.id

    assert Enum.sort(rows) == [
             13_426,
             13_839,
             13_840,
             13_841,
             13_842,
             14_698,
             16_145,
             16_147,
             16_508,
             16_574,
             18_061,
             18_062,
             18_168,
             18_170,
             19_001
           ]
  end
end
