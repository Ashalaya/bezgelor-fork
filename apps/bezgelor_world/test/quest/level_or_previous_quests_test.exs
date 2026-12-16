defmodule BezgelorWorld.Quest.LevelOrPreviousQuestsTest do
  @moduledoc """
  Quest2 `preq_flags` bit 1 (value 2): the quest can be taken at its level *or* once its previous
  quests are done; either suffices. The client's quest check (FUN_140552550) fails the level
  only when the player is below `preq_level` and the previous quests (FUN_140552a70) are not
  met; without the bit the level and the previous quests are two separate checks.

  Real client data: "Ghost Intel" (6981, Recruiter Emilija 32758) has `preq_level` 11,
  `preq_flags` 2 and `preq_quest0` "Caretaker Showdown" (6972). Emilija is visible from level 11
  or once 6972 is done (her visibility prerequisite 17940, an OR of Level >= 11 and QuestState
  6972 = Completed), so the client offered the quest at level 11 without 6972 and the server
  refused it. "Caretaker Showdown" itself (`preq_flags` 0) still needs both.
  """
  use ExUnit.Case, async: true

  import BezgelorWorld.WhyFixtures, only: [snap: 1]

  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}
  alias BezgelorWorld.Why.Quest, as: WhyQuest

  @ghost_intel 6981
  @caretaker_showdown 6972
  @taste_of_augmentation 6971
  @emilija 32758
  @exile 167

  defp ctx(level, giver) do
    %{
      visible_creatures: MapSet.new([giver]),
      level: level,
      race: 1,
      class: 1,
      faction: @exile,
      meets_prerequisite: fn _ -> true end,
      item: nil,
      now: ~U[2026-12-14 12:00:00Z]
    }
  end

  defp done(ids), do: QuestLog.new(for id <- ids, do: %{id: id, state: 3, objectives: []})

  test "the client data is as described" do
    {:ok, info} = Info.get(@ghost_intel)
    assert Info.field(info, :preq_level) == 11
    assert Info.field(info, :preq_flags) == 2
    assert info.prerequisite_quests == [@caretaker_showdown]
    assert @emilija in Relations.givers(@ghost_intel)

    {:ok, showdown} = Info.get(@caretaker_showdown)
    assert Info.field(showdown, :preq_flags) == 0
  end

  test "Ghost Intel is taken at level 11 without Caretaker Showdown, as the client offers it" do
    assert {:ok, log, _} = QuestLog.accept(QuestLog.new(), @ghost_intel, ctx(11, @emilija))
    assert QuestLog.quest_state(log, @ghost_intel) == 1

    assert {:ok, _, _} = QuestLog.accept(QuestLog.new(), @ghost_intel, ctx(12, @emilija))
  end

  test "Ghost Intel is taken below level 11 once Caretaker Showdown is done" do
    log = done([@taste_of_augmentation, @caretaker_showdown])
    assert {:ok, _, _} = QuestLog.accept(log, @ghost_intel, ctx(10, @emilija))
  end

  test "Ghost Intel is refused below level 11 without Caretaker Showdown" do
    assert {:error, :prerequisites} =
             QuestLog.accept(QuestLog.new(), @ghost_intel, ctx(10, @emilija))
  end

  test "a quest without the bit still needs both its level and its previous quests" do
    [giver | _] = Relations.givers(@caretaker_showdown)

    assert {:error, :prerequisites} =
             QuestLog.accept(QuestLog.new(), @caretaker_showdown, ctx(12, giver))

    assert {:error, :prerequisites} =
             QuestLog.accept(done([@taste_of_augmentation]), @caretaker_showdown, ctx(6, giver))

    assert {:ok, _, _} =
             QuestLog.accept(done([@taste_of_augmentation]), @caretaker_showdown, ctx(7, giver))
  end

  test "/c why names no blocker when either one is met, and both as alternatives when neither is" do
    assert {:ok, []} = WhyQuest.blockers(@ghost_intel, snap(%{level: 11}))

    assert {:ok, []} =
             WhyQuest.blockers(@ghost_intel, snap(%{level: 10, log: done([@caretaker_showdown])}))

    assert {:ok, [%{text: text}]} = WhyQuest.blockers(@ghost_intel, snap(%{level: 10}))
    assert text == "needs level 11 (you are level 10), or finish 'Caretaker Showdown' first"
  end
end
