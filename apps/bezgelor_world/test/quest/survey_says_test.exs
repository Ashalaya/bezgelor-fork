defmodule BezgelorWorld.Quest.SurveySaysTest do
  @moduledoc """
  "Survey Says" (5970, GitHub 973; player reports 629, 1501, 1729).

  The quest has two objectives on the same five Fallen Surveyors (TargetGroup 2901, Creature2
  26656 to 26658): 9038, a hidden checklist (type 14, count 5, no text of its own), and 9039, the
  one the player reads ("Search for survey data on fallen surveyors in Howling Hills", type 12,
  count 1). Searching the first surveyor completed 9039 and left only the hidden checklist, so the
  quest log showed no objective for the other four, and players stopped at 4 of 5. The quest's own
  text says the quest is done when none of the dead surveyors has the data ("None of the dead
  surveyors have the data?"): the visible objective is done with the checklist, not with its first
  unit (`Quest.Info.checklist_follower?/2`).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 5970
  @units [
    {26_656, [-1692.3, -834.8, -2421.9, 1], 0},
    {26_656, [-1748.7, -838.3, -2395.4, 1], 1},
    {26_657, [-1791.9, -841.4, -2390.5, 1], 2},
    {26_657, [-1798.8, -840.2, -2363.5, 1], 3},
    {26_658, [-1820.9, -842.3, -2328.3, 1], 4}
  ]

  defp new_log do
    QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil}])
  end

  defp search(log, {creature_id, position, bit}) do
    groups = MapSet.new(Relations.target_groups(creature_id))
    event = {:activate, creature_id}
    match? = fn _quest_id, o -> ObjectiveRules.matches?(o, event, groups) end

    {:ok, log, _events} =
      QuestLog.objective_update_by_unit(log, match?, 1, {{creature_id, position}, 300_000}, bit)

    log
  end

  test "the quest is the two objectives of the client data" do
    {:ok, info} = Info.get(@quest)
    assert Enum.map(info.objectives, & &1.id) == [9038, 9039]
    assert Info.checklist?(Enum.at(info.objectives, 0))
    assert Info.checklist_follower?(Enum.at(info.objectives, 1), info.objectives)
    refute Info.checklist_follower?(Enum.at(info.objectives, 0), info.objectives)
  end

  test "the visible objective stays open while surveyors are left" do
    log =
      Enum.reduce(Enum.take(@units, 4), new_log(), fn unit, log ->
        log = search(log, unit)
        quest = log.quests[@quest]
        assert quest.state == 1
        assert Enum.at(quest.objectives, 1) == 0
        log
      end)

    assert log.quests[@quest].objectives == [4, 0]
  end

  test "the fifth surveyor finishes both objectives and the quest" do
    log = Enum.reduce(@units, new_log(), &search(&2, &1))
    quest = log.quests[@quest]
    assert quest.objectives == [5, 1]
    assert quest.state == 2
  end

  test "loading an old 4/5 save reopens the visible objective until the last search" do
    log = Enum.reduce(Enum.take(@units, 4), new_log(), &search(&2, &1))
    saved = %{log.quests[@quest] | objectives: [4, 1]}

    loaded = QuestLog.new([saved])
    assert [%{flags: 2, objectives: [0b01111, 0]}] = QuestLog.init_packet(loaded).active
    assert search(loaded, hd(@units)) == log

    finished = search(loaded, List.last(@units))
    assert %{state: 2, objectives: [5, 1]} = finished.quests[@quest]
    assert QuestLog.new([finished.quests[@quest]]) == finished
  end

  test "a searched surveyor is spent while another of the same kind is still usable" do
    [{id, position, _} = unit, {id, other, _} | _] = @units
    log = new_log() |> search(unit) |> search(unit)
    assert log.quests[@quest].objectives == [1, 0]
    assert PlayerQuests.unit_spent?(%{quests: log}, id, {{id, position}, 300_000})
    assert PlayerQuests.unit_usable?(%{quests: log}, id, {{id, other}, 300_000})
  end

  test "with the switch off the first surveyor completes the visible objective, as before" do
    Application.put_env(:bezgelor_world, :checklist_followers, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :checklist_followers) end)

    log = search(new_log(), hd(@units))
    assert log.quests[@quest].objectives == [1, 1]
    assert QuestLog.new([log.quests[@quest]]) == log
  end
end
