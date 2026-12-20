defmodule BezgelorWorld.Spell.ForcedMoveBlinkTest do
  @moduledoc """
  ForcedMove (Spell4Effects type 3) mode 8 on the caster: the caster moves to its primary target,
  as mode 9 does (Envelop's first tier 2566 is mode 8, its tiers 2-4 mode 9).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.SupportEffects

  @caster %{guid: 1, type: :creature, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, faction: 219}
  @target %{guid: 2, type: :player, position: {10.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, faction: 166}

  defp move(mode, targets) do
    effect = %{id: 1, effectType: 3, dataBits00: mode, targetFlags: 1}
    self = hd(targets)
    SupportEffects.apply(3, effect, 1, self, 0, %{id: 2566}, @caster, [], {targets, [], []})
  end

  test "mode 8 on the caster: to its primary target, stopping short, as mode 9" do
    targets = [%{flags: 1, unit: @caster, effects: []}, %{flags: 2, unit: @target, effects: []}]
    {_, [{:forced_move, 1, {x, _, z}}], _} = move(8, targets)
    {_, [{:forced_move, 1, to9}], _} = move(9, targets)
    assert {x, 0.0, z} == to9
    assert_in_delta x, 8.5, 0.001
    assert_in_delta z, 0.0, 0.001
  end

  test "to a target a script made untargetable (Wrathbone's Leap Target): onto it, not short of it" do
    marker = %{@target | type: :creature, faction: 219} |> Map.put(:untargetable?, true)
    targets = [%{flags: 1, unit: @caster, effects: []}, %{flags: 2, unit: marker, effects: []}]
    {_, [{:forced_move, 1, {x, _, z}}], _} = move(9, targets)
    assert_in_delta x, 10.0, 0.001
    assert_in_delta z, 0.0, 0.001
  end

  test "mode 8 on the caster without a primary target moves nothing" do
    assert {_, [], _} = move(8, [%{flags: 1, unit: @caster, effects: []}])
  end

  test "a creature whose target left the circle moves to where the cast was aimed (an ore wurm's Undermine)" do
    effect = %{id: 1, effectType: 3, dataBits00: 9, targetFlags: 1}
    self = %{flags: 1, unit: @caster, effects: []}
    opts = [target_position: {20.0, 0.0, 0.0}]

    assert {_, [{:forced_move, 1, {x, _, z}}], _} =
             SupportEffects.apply(3, effect, 1, self, 0, %{id: 40_572}, @caster, opts, {[self], [], []})

    assert_in_delta x, 18.5, 0.001
    assert_in_delta z, 0.0, 0.001

    # A player's cast is not given an aimed point, and moves nothing without its target.
    player = %{@caster | type: :player}
    me = %{self | unit: player}
    assert {_, [], _} = SupportEffects.apply(3, effect, 1, me, 0, %{id: 40_572}, player, [], {[me], [], []})
  end
end
