defmodule BezgelorWorld.Spell.SpellModificationsTest do
  @moduledoc """
  ModifySpell (55) rows read from Spell4Modification (`Spell.SpellModifications`, #2590). Each
  applied row is checked against the tooltip that prints its numbers (build 16042):

    * Inspirational Charge's Empower 57753 (Esper AMP 443): Telekinetic Strike and Mind Over Body
      cast 0.25 s faster.
    * Unfair Advantage's stealth buff 60985 (Stalker AMP 865): "Attacks that consume Suit Power when
      used from Stealth cost ? less Suit Power" (8, at least 1).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, SpellModifications, Vital}

  @tk_cast_row 208_792
  @unfair_row 148_126
  # Shared AMP rows no class wheel shows (277, 852): left inert.
  @path_row 148_947
  @suit_power_row 148_031

  # Esper Telekinetic Strike and Mind Over Body (group 609): 1.25 s casts.
  @tk_strike 32_893
  @mind_over_body 32_820
  # Stalker Ruin and Phlebotomize (group 327): 40 and 5 Suit Power.
  @ruin 38_841
  @phlebotomize 38_899
  @suit_power 8

  defp row(spell4, id), do: Enum.find(Store.get_spell4_effects(spell4), &(&1.id == id))

  # A unit holding the aura of row `id` of `spell4`, as `AuraEffects` builds it.
  defp holder(rows) do
    auras =
      for {{spell4, id}, n} <- Enum.with_index(rows) do
        effect = row(spell4, id)
        assert AuraEffects.handles?(effect), "row #{id} of #{spell4} is not kept as an aura"

        AuraEffects.aura(effect, n + 1, %{id: spell4}, %{guid: 1}, %{
          spell_mod: SpellModifications.from_effect(effect)
        })
        |> Map.put(:applied_at, n)
      end

    %{guid: 1, properties: %{}, auras: [], spell_mod_auras: SpellModifications.auras(auras)}
  end

  defp spell(id) do
    {:ok, spell4} = Store.get(:spells, id)
    spell4
  end

  test "every applied row is a lasting ModifySpell row with its Spell4Modification numbers" do
    for {spell4, id} <- [{57_753, @tk_cast_row}, {60_985, @unfair_row}] do
      effect = row(spell4, id)
      assert effect.effectType == 55
      assert AuraEffects.lasting?(effect)
      assert [_ | _] = SpellModifications.from_effect(effect).rows, "row #{id} has no Spell4Modification rows"
    end

    assert Enum.sort(SpellModifications.rows()) == Enum.sort([@tk_cast_row, @unfair_row])
  end

  test "Inspirational Charge's Empower casts Telekinetic Strike and Mind Over Body 0.25 s faster" do
    unit = holder([{57_753, @tk_cast_row}])

    for id <- [@tk_strike, @mind_over_body] do
      assert spell(id).cast_time == 1_250
      modified = SpellModifications.modify_spell(spell(id), unit)
      assert modified.cast_time == 1_000
      assert modified.cooldown == spell(id).cooldown
    end

    assert SpellModifications.modify_spell(spell(@ruin), holder([{57_753, @tk_cast_row}])) == spell(@ruin)
    assert SpellModifications.modify_spell(spell(@tk_strike), %{guid: 1}) == spell(@tk_strike)
  end

  test "Unfair Advantage takes 8 off Suit Power costs, never below 1" do
    plain = %{guid: 1, properties: %{}, auras: []}
    assert [%{vital: @suit_power, amount: 40}] = Vital.costs(@ruin, plain)
    assert [%{vital: @suit_power, amount: 5}] = Vital.costs(@phlebotomize, plain)

    unit = holder([{60_985, @unfair_row}])
    assert [%{vital: @suit_power, amount: ruin}] = Vital.costs(@ruin, unit)
    assert_in_delta ruin, 32, 0.001
    assert [%{vital: @suit_power, amount: phlebotomize}] = Vital.costs(@phlebotomize, unit)
    assert_in_delta phlebotomize, 1, 0.001
  end

  test "rows without a tooltip check stay inert; Nano Field's own row keeps its handling" do
    # A legacy "Lower Cast Time - DOT Spells" item row (15 s): x0.05 would not be "lower".
    refute AuraEffects.handles?(row(13_461, 22_305))
    refute SpellModifications.handles?(row(13_461, 22_305))
    refute AuraEffects.handles?(row(57_796, @path_row))
    refute AuraEffects.handles?(row(59_386, @suit_power_row))
    assert AuraEffects.handles?(row(73_025, 188_986))
    refute SpellModifications.handles?(row(73_025, 188_986))
  end

  test "type 0 bounds: data03 1 is a floor, data03 0 with data02 a ceiling; type 1 multiplies" do
    # "Increases the range of Impact and Barrage by 5m" (40275): +5, at most 1000.
    range = %{modificationTypeEnum: 0, data00: 1.0, data01: 5.0, data02: 1000.0, data03: 0.0}
    assert SpellModifications.modify(25.0, range) == 30.0
    assert SpellModifications.modify(998.0, range) == 1000.0

    # A 250 ms cut never takes a cast time below 0.
    cast = %{modificationTypeEnum: 0, data00: 1.0, data01: -250.0, data02: 0.0, data03: 1.0}
    assert SpellModifications.modify(1250.0, cast) == 1000.0
    assert SpellModifications.modify(100.0, cast) == 0.0

    assert_in_delta SpellModifications.modify(25.0, %{modificationTypeEnum: 1, data00: 0.98}), 24.5, 0.001
  end
end
