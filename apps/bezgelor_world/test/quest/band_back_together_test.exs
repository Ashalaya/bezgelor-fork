defmodule BezgelorWorld.Quest.BandBackTogetherTest do
  @moduledoc """
  "Getting the Band Back Together" (5917, Leviathan's Rest), objective 8911: a TalkToTargetGroup
  (type 18, a checklist) of 6 over TargetGroup 2794, the Archaeologists (26308), Wounded Scientists
  (26344) and Stranded Scientists (26703). Player report 481 stopped at 5 of 6 with the remaining
  units no longer usable (GitHub 1113).

  The world stands 11 such units, captured without a checklist index; each needs a bit of its own
  (`BezgelorWorld.Quest.ChecklistIndex`), and talking to six distinct units completes the step.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{ClientActivation, Info, QuestLog}
  alias BezgelorWorld.Zone.Creatures

  @quest 5917
  @objective 8911
  @world 22
  @units [26_308, 26_344, 26_703]

  setup_all do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@world)
    {:ok, units: Enum.filter(defs, &(&1.creature_id in @units))}
  end

  defp talk(log, unit) do
    match? = fn quest_id, o -> quest_id == @quest and o.id == @objective end

    {:ok, log, _events} =
      QuestLog.objective_update_by_unit(
        log,
        match?,
        1,
        {{unit.creature_id, unit.position}, 300_000},
        unit.quest_checklist_idx
      )

    log
  end

  test "every unit of the step has a checklist bit of its own", %{units: units} do
    assert length(units) >= 6
    idx = Enum.map(units, & &1.quest_checklist_idx)
    assert Enum.all?(idx, &(is_integer(&1) and &1 >= 0 and &1 < 32))
    assert length(Enum.uniq(idx)) == length(idx)
  end

  test "after five talks the rest still offer the talk, and the sixth completes the step", %{
    units: units
  } do
    {:ok, info} = Info.get(@quest)
    index = Enum.find_index(info.objectives, &(&1.id == @objective))
    objective = Enum.at(info.objectives, index)
    assert objective.count == 6 and Info.checklist?(objective)

    log =
      QuestLog.new([
        %{
          id: @quest,
          state: 1,
          flags: 2,
          objectives: List.duplicate(0, length(info.objectives)),
          reset: nil
        }
      ])

    {five, rest} = Enum.split(Enum.sort_by(units, & &1.quest_checklist_idx), 5)
    log = Enum.reduce(five, log, &talk(&2, &1))
    quest = log.quests[@quest]
    assert Enum.at(quest.objectives, index) == 5

    for u <- rest do
      refute QuestLog.checklist_bit?(quest, objective, index, u.quest_checklist_idx),
             "unit #{u.creature_id} (bit #{u.quest_checklist_idx}) reads done after five talks"

      # The count the client shows (the set bits of the mask), not the mask's value.
      assert {:talk_to, @quest} in ClientActivation.dialog(u.creature_id, %{
               @quest => {1, quest.objectives}
             }),
             "unit #{u.creature_id} offers no talk at 5 of 6"
    end

    log = talk(log, hd(rest))
    assert Enum.at(log.quests[@quest].objectives, index) == 6
    assert QuestLog.objective_complete?(log, @quest, index)
  end
end
