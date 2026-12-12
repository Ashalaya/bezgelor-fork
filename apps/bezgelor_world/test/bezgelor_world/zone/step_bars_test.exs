defmodule BezgelorWorld.Zone.StepBarsTest do
  @moduledoc """
  `BezgelorWorld.Zone.StepBars.plan/4`: the step bar of Show and Tell (4766, objective 6583) is shown only in a
  slot no other source holds, and hidden only while the slot is still its own (a vehicle's or an aura's bar
  in slot 0 is not wiped). The other sources are given as the `occupied?` predicate here; the zone builds it
  from `Pets`, `PlayerAuras` and `Mounts` (`Zone.Instance`, `bar_occupied?/2`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.StepBars

  @guid 0x1234
  defp near, do: fn _creature, _reach -> true end
  defp far, do: fn _creature, _reach -> false end
  defp free, do: fn _slot -> false end
  defp vehicle_in_slot_0, do: fn slot -> slot == 0 end

  defp info(progress \\ [1, 0, 0, 0, 0], extra \\ %{}) do
    Map.merge(
      %{
        quests: QuestLog.new([%{id: 4766, state: 1, flags: 2, objectives: progress, reset: nil}])
      },
      extra
    )
  end

  defp shown_set(out) do
    for {:to_player, :server_show_action_bar, bin} <- out, do: bin
  end

  test "the bar is shown near the airman with the step open and slot 0 free" do
    {bar, out} = StepBars.plan(@guid, info(), near(), free())

    assert bar == %{
             quest: 4766,
             index: 1,
             creature: 17_621,
             shortcut_set: 0,
             set: 138,
             reach: 20.0,
             switch: :show_and_tell_illusions
           }

    assert [_show] = shown_set(out)
  end

  test "no bar away from the airman, once the step is done, or when another source holds slot 0" do
    assert {nil, []} = StepBars.plan(@guid, info(), far(), free())
    assert {nil, []} = StepBars.plan(@guid, info([1, 1, 0, 0, 0]), near(), free())
    assert {nil, []} = StepBars.plan(@guid, info(), near(), vehicle_in_slot_0())
  end

  test "a bar shown is hidden on leaving the reach, with slot 0 free" do
    {bar, _} = StepBars.plan(@guid, info(), near(), free())
    {nil, out} = StepBars.plan(@guid, info([1, 0, 0, 0, 0], %{step_bar: bar}), far(), free())
    assert [{:to_player, :server_show_action_bar, _hide}] = out
  end

  test "a bar shown is not wiped when a vehicle has taken slot 0 since" do
    {bar, _} = StepBars.plan(@guid, info(), near(), free())

    {nil, out} =
      StepBars.plan(@guid, info([1, 0, 0, 0, 0], %{step_bar: bar}), far(), vehicle_in_slot_0())

    assert out == []
  end

  test "shown_bar answers the bar button lookup for the step bar's slot only" do
    {bar, _} = StepBars.plan(@guid, info(), near(), free())
    shown = info([1, 0, 0, 0, 0], %{step_bar: bar})
    assert StepBars.shown_bar(shown, 0) == 138
    assert StepBars.shown_bar(shown, 1) == nil
    assert StepBars.shown_bar(info(), 0) == nil
  end
end
