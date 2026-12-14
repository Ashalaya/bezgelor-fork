defmodule BezgelorWorld.ChecklistUnitsCountTest do
  @moduledoc """
  A checklist objective needs as many usable units as its count (#960).

  The Storm's Power (6576), objective 10373 "Disable the storm emitters", is an
  ActivateTargetGroupChecklist of 13: progress is one bit per emitter (its QuestChecklistIdx,
  `BezgelorWorld.Quest.ChecklistIndex`), and an emitter that respawns has the same bit, so it
  counts once. The designed spawns stood 12 emitters (`MAX_SPAWNS_PER_OBJECTIVE`, a cap the
  respawn covers for a plain count, not for a checklist), so 13 was out of reach. One of the
  twelve, on the ridge at (-3597.7, -3273.4), was never used either: every player of the quest
  on production since the 1.2.1 release stopped at 11 with checklist 4031 (bit 6 unset).
  """
  use ExUnit.Case, async: true

  # The designed spawns are committed data: no client tables, no database.
  @moduletag :no_client_data

  alias BezgelorWorld.DesignedSpawns

  @emitters [30_817, 30_818, 30_819, 30_820, 30_821]

  defp emitters do
    for s <- DesignedSpawns.for_world(22), s.creature_id in @emitters, s.quest_id == 6576, do: s
  end

  test "The Storm's Power stands all 13 storm emitters its checklist counts" do
    assert length(emitters()) == 13
  end

  test "no storm emitter stands on the ridge place no player could use" do
    on_ridge =
      for %{position: [x, _y, z]} = s <- emitters(),
          :math.sqrt((x + 3597.688) ** 2 + (z + 3273.391) ** 2) < 1.0,
          do: s

    assert on_ridge == []
  end
end
