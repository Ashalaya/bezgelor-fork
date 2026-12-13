defmodule BezgelorWorld.Quest.KillGroupFormsTest do
  @moduledoc """
  A KillCreature objective counts the other members of its own reward-pane TargetGroup only when they
  carry the same name as the creature it names (Wrathbone 67944 and 71226, objective 18742). Eleven
  objectives list a second creature in that group; in ten of them it is another unit (a decoy, a console,
  trash), and killing it must not complete the step.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{ObjectiveRules, Relations}

  # {objective, data, TargetGroup, [other group member that is killed], counts?}
  @cases [
    {18742, 67_944, 12_310, 71_226, true},
    {7969, 23_419, nil, 23_381, false},
    {12_628, 33_030, nil, 33_029, false},
    {13_952, 46_450, nil, 46_817, false},
    {15_316, 51_818, nil, 51_715, false},
    {15_317, 43_075, nil, 51_824, false},
    {15_318, 51_819, nil, 51_825, false},
    {15_319, 51_823, nil, 51_826, false},
    {15_351, 50_557, nil, 50_558, false},
    {15_893, 47_465, nil, 47_571, false},
    {17_805, 55_051, nil, 55_048, false}
  ]

  defp objective(id, data) do
    {:ok, row} = BezgelorData.Store.get(:quest_objectives, id)

    %{
      id: id,
      type: 2,
      data: data,
      count: 1,
      flags: 0,
      target_group: Map.get(row, :targetGroupIdRewardPane, 0)
    }
  end

  for {id, data, _tg, other, counts?} <- @cases do
    test "objective #{id}: killing #{other} #{if counts?, do: "counts", else: "does not count"}" do
      o = objective(unquote(id), unquote(data))
      other = unquote(other)

      assert ObjectiveRules.matches?(
               o,
               {:kill, other},
               MapSet.new(Relations.target_groups(other))
             ) ==
               unquote(counts?)

      # The creature the objective names always counts.
      assert ObjectiveRules.matches?(
               o,
               {:kill, o.data},
               MapSet.new(Relations.target_groups(o.data))
             )
    end
  end
end
