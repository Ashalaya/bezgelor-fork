defmodule BezgelorData.PerfAchievementDefinitionTest do
  # async: false: call counting is global to the node.
  use ExUnit.Case, async: false

  alias BezgelorData.{AchievementIndex, Store}

  test "every achievement's definition holds the checklist rows a pass over the table gives" do
    checklists = Store.list(:achievement_checklists)
    by_id = Enum.group_by(checklists, & &1.achievementId)
    assert map_size(by_id) > 1_000

    for a <- Store.list(:achievements) do
      expected =
        by_id
        |> Map.get(a.id, [])
        |> Enum.map(fn c ->
          %{
            bit: c.bit,
            object_id: c.objectId,
            object_id_alt: c.objectIdAlt,
            prerequisite_ids:
              [c.prerequisiteId, c.prerequisiteIdAlt]
              |> Enum.reject(&(&1 in [0, nil]))
              |> Enum.uniq()
          }
        end)
        |> Enum.sort_by(& &1.bit)

      assert AchievementIndex.definition_for_row(a).checklist == expected
    end
  end

  test "defining an achievement lists no table" do
    rows = Store.list(:achievements) |> Enum.take(20)
    mfa = {Store, :list, 1}
    :erlang.trace_pattern(mfa, true, [:call_count])
    Enum.each(rows, &AchievementIndex.definition_for_row/1)
    {:call_count, calls} = :erlang.trace_info(mfa, :call_count)
    :erlang.trace_pattern(mfa, false, [:call_count])

    assert calls == 0
  end
end
