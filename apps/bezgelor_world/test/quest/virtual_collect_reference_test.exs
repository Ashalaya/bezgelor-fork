defmodule BezgelorWorld.Quest.VirtualCollectReferenceTest do
  @moduledoc """
  VirtualCollect (32) objectives that name no unit (no TargetGroup, no creature in their text) count
  the units Jabbithole recorded for their quest (`virtual_collect_reference.json`,
  `tools/ground_truth/jabbithole_virtual_collect.py`): its creatures killed, its objects used.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, Relations}

  defp objective(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    Enum.find(info.objectives, &(&1.id == objective_id))
  end

  defp counts?(o, {_kind, creature_id} = event),
    do: ObjectiveRules.matches?(o, event, Relations.target_groups(creature_id))

  test "Lucido's Last Nap (7148): killing Carmine Lucido drops his virtual item" do
    o = objective(7148, 13_426)
    assert o.type == 32 and o.target_group in [0, nil]
    assert ObjectiveRules.virtual_collect_reference(o).kill == [34_803]
    assert counts?(o, {:kill, 34_803})
    refute counts?(o, {:activate, 34_803})
  end

  test "Refrigerator Raiders (8025): using the Medical Refrigerator counts, killing it does not" do
    o = objective(8025, 16_145)
    assert ObjectiveRules.virtual_collect_reference(o).use == [51_030]
    assert counts?(o, {:activate, 51_030})
    refute counts?(o, {:kill, 51_030})
  end

  test "an objective with a TargetGroup or units named in its text has no entry" do
    for id <- [18_016, 18_496, 21_460] do
      {:ok, row} = BezgelorData.Store.get_quest_objective(id)
      assert ObjectiveRules.virtual_collect_reference(%{id: id, type: row.type}) == %{kill: [], use: []}
    end

    refute ObjectiveRules.virtual_collect_reference(%{id: 13_426, type: 5}).kill != []
  end
end
