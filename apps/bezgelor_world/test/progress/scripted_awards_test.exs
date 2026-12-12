defmodule BezgelorWorld.Progress.ScriptedAwardsTest do
  @moduledoc """
  Achievement 1296 "Warbot Wrangler" (Achievement type 12, a scripted one nothing in the event stream
  completes) is part of the AnimState prerequisite of the Camp Icefury ship controls (Creature2 27196,
  prerequisite 12979), so a character that never had it awarded saw controls the client treated as
  inactive: retest of quest 3963 on vm1, 2026-11-30 (production reports 47, 53, 58, 59, 85, 89, 141).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Progress.{Achievements, Engine, ScriptedAwards}

  @now ~U[2026-11-30 12:00:00Z]
  @warbot 12_526

  defp state do
    Engine.new(
      1,
      "Tester",
      %{level: 5, race: 1, class: 1, faction_id: 167, active_path: 0, world_id: 426},
      %{achievements: [], titles: [], active_title: 0, reputations: %{}}
    )
  end

  defp handle(state, event), do: Engine.handle(state, event, @now)

  test "the achievement is a scripted one the stream alone never completes" do
    assert {:ok, %{achievementTypeId: 12, worldZoneId: 35}} =
             BezgelorData.Store.get_achievement(1296)

    {s, _} = handle(state(), {:kill, 1, 0})
    refute Achievements.completed?(s.achievements, 1296)
  end

  test "killing the Warbot that guards the ships awards it" do
    {s, effects} = handle(state(), {:kill, @warbot, 0})
    assert Achievements.completed?(s.achievements, 1296)
    assert Enum.any?(effects, &match?({:save_achievements, _}, &1))
  end

  test "handing in quest 3487 awards it (a character that did the quest before this existed)" do
    {s, _} = handle(state(), {:quest_complete, 3487})
    assert Achievements.completed?(s.achievements, 1296)
  end

  test "accepting 3963 awards it (a GM `quest add` that skipped the kill)" do
    assert ScriptedAwards.for_quest_accepted(3963) == [1296]
    {s, _} = handle(state(), {:scripted_grant, 1296})
    assert Achievements.completed?(s.achievements, 1296)
  end

  test "it is awarded once, and other kills and quests award nothing" do
    {s, _} = handle(state(), {:kill, @warbot, 0})
    {_, again} = handle(s, {:kill, @warbot, 0})
    refute Enum.any?(again, &match?({:save_achievements, [%{achievement_id: 1296}]}, &1))

    {s2, _} = handle(state(), {:quest_complete, 3963})
    refute Achievements.completed?(s2.achievements, 1296)
    assert ScriptedAwards.for_kill(1) == []
  end

  test "Outpost M-13: the Hive Queen's death awards Bug Hunt (1937), on normal and veteran" do
    assert {:ok, %{achievementTypeId: 12, worldZoneId: 1582}} = BezgelorData.Store.get_achievement(1937)

    for queen <- [23_513, 69_078] do
      {s, _} = handle(state(), {:kill, queen, 245})
      assert Achievements.completed?(s.achievements, 1937), "queen #{queen}"
    end
  end
end
