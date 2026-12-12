defmodule BezgelorWorld.Zone.RockridgeRecoveryTest do
  @moduledoc """
  "OPERATIONS: Rockridge Recovery" (Explorer mission 3180, PathExplorerActivate 71): activate the four
  Dead Explorers of TargetGroup 8152 (53484, 53504, 53505, 53506). The mission is a checklist: one bit
  per unit, the unit's QuestChecklistIdx, which the client reads to draw a unit done (the units' visibility
  and anim-state prerequisite 23659 reads the mission's state and checklist). The four designed units
  carried no index, so every one was bit 0: after the first, all read as done and the other three
  could not be used (player report 2099, progress stayed at 1/4).
  """
  use BezgelorDb.DataCase

  alias BezgelorWorld.Path.Missions
  alias BezgelorWorld.Zone.Creatures

  @explorers [53_484, 53_504, 53_505, 53_506]
  @mission 3180

  test "the four Dead Explorers of the mission have a bit each" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)

    bits =
      for %{creature_id: c} = d <- defs, c in @explorers, do: d.quest_checklist_idx

    assert length(bits) == 4
    assert Enum.sort(bits) == [0, 1, 2, 3]
  end

  test "a unit's own bit is the one the mission sets" do
    row = BezgelorData.Paths.mission(@mission)
    target = BezgelorData.Paths.target(row)
    progress = Missions.new(row)

    progress = Missions.add_check(progress, target, 2)
    assert progress.objective_flags == 0b0100

    # a unit whose bit is taken (or that has none) takes the lowest clear one
    progress = Missions.add_check(progress, target, 2)
    assert progress.objective_flags == 0b0101
    progress = Missions.add_check(progress, target, nil)
    assert progress.objective_flags == 0b0111
    progress = Missions.add_check(progress, target, 3)
    assert progress.completed
    assert progress.objective_flags == 0b1111
  end
end
