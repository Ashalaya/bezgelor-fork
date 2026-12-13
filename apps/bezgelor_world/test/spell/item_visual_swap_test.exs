defmodule BezgelorWorld.Spell.ItemVisualSwapTest do
  @moduledoc """
  ItemVisualSwap (Spell4Effects type 76): the client builds its own effect object for it (effect
  factory 0x140718120, case 11), so the server lists it for the client as a lasting visual effect.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, Caster, EffectCoverage}

  # Spell 25643: ItemVisualSwap row 41537 (until removed, dataBits00 3, dataBits01 618) on its target.
  @spell 25_643

  test "a lasting ItemVisualSwap row is listed and kept as an aura; it counts as visual" do
    row = Enum.find(Store.get_spell4_effects(@spell), &(&1.effectType == 76))
    assert EffectCoverage.outcome(row) == :visual
    assert 76 in AuraEffects.visual_types()

    {:ok, spell4} = Store.get(:spells, @spell)
    caster = %{guid: 1, type: :player, faction: 166, health: 100, max_health: 100}
    target = %{guid: 2, type: :player, faction: 166, health: 100, max_health: 100}
    targets = [%{flags: 1, unit: caster, effects: []}, %{flags: 2, unit: target, effects: []}]

    {[_, t], actions, _} = Caster.run_effect(row, spell4, caster, {targets, [], []})
    assert [%{entry: %{effectType: 76}}] = t.effects
    assert Enum.any?(actions, &match?({:apply_aura, 2, _}, &1))
  end
end
