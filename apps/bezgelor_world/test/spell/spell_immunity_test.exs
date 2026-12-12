defmodule BezgelorWorld.Spell.SpellImmunityTest do
  @moduledoc """
  SpellImmunity (Spell4Effects type 32, `Spell.AuraEffects`): an aura naming the spells its
  holder is immune to, by Spell4 (selector 0), Spell4Base (1) or spell group (2); `Spell.Caster`
  leaves the holder out of every row of such a spell.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster}

  # [TEST] Power Punch: a Damage on its primary target, in spell group 2 (the knockbacks).
  @power_punch 2_268
  # Knockback Immunity: SpellImmunity, selector 2, group 2, for 20 s.
  @knockback_immunity 2_269

  defp player, do: %{guid: 1, type: :player, health: 100, max_health: 100, faction: 167, level: 10}

  defp creature(immunities),
    do: %{guid: 77, type: :creature, health: 1_000, max_health: 1_000, faction: 219, level: 10, alive?: true, entity_type: 10, spell_immunities: immunities}

  defp run(spell4_id, caster, target) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    targets = [%{flags: 1, unit: caster, effects: []}, %{flags: 2, unit: target, effects: []}]

    spell4_id
    |> Store.get_spell4_effects()
    |> Enum.reduce({targets, [], []}, &Caster.run_effect(&1, spell4, caster, &2, %{}, %{}))
  end


  test "Knockback Immunity puts {group, 2} on its target for 20 s" do
    {_, actions, _} = run(@knockback_immunity, player(), creature([]))
    auras = for {:apply_aura, 77, aura} <- actions, do: aura
    assert [%{spell_immunity: {2, 2}}] = auras
    assert Auras.spell_immunities(%{1 => hd(auras)}) == [{2, 2}]
  end

  test "a holder immune to the knockback group is left out of Power Punch; others are hit" do
    {:ok, punch} = Store.get(:spells, @power_punch)
    assert 2 in Store.get_spell4_groups(@power_punch)

    assert Caster.spell_immune?(creature([{2, 2}]), punch, player())
    refute Caster.spell_immune?(creature([{2, 34}]), punch, player())
    refute Caster.spell_immune?(creature([]), punch, player())

    {[_, immune], _, _} = run(@power_punch, player(), creature([{2, 2}]))
    {[_, hit], _, _} = run(@power_punch, player(), creature([]))
    assert immune.effects == []
    assert hit.effects != []
  end

  test "by Spell4 and by Spell4Base, and never against the holder's own spell" do
    {:ok, punch} = Store.get(:spells, @power_punch)
    assert Caster.spell_immune?(creature([{0, @power_punch}]), punch, player())
    assert Caster.spell_immune?(creature([{1, punch.base_spell_id}]), punch, player())
    refute Caster.spell_immune?(creature([{0, @power_punch + 1}]), punch, player())
    holder = creature([{0, @power_punch}])
    refute Caster.spell_immune?(holder, punch, holder)
  end
end
