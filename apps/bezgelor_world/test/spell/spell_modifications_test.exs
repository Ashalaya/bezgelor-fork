defmodule BezgelorWorld.Spell.SpellModificationsTest do
  @moduledoc """
  ModifySpell (55) rows read from Spell4Modification (`Spell.SpellModifications`, #2590). Each
  applied row is checked against the tooltip that prints its numbers (build 16042):

    * AMP 277 (57796): "Decreases the cooldown on your Path action by 17%".
    * Inspirational Charge's Empower 57753 (AMP 443): Telekinetic Strike and Mind Over Body cast
      0.25 s faster.
    * AMPs 852-854 (59386-59388): "Suit Power costs are reduced by 2%" (4 %, 6 %).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, SpellModifications, Vital}

  @path_row 148_947
  @tk_cast_row 208_792
  @suit_power_rows [148_031, 148_050, 148_054]

  # Explorer's Safe Fall, a path ability (group 458): 10 s cooldown.
  @safe_fall 57_781
  # Esper Telekinetic Strike and Mind Over Body (group 609): 1.25 s casts.
  @tk_strike 32_893
  @mind_over_body 32_820
  # Stalker Ruin (group 327): 40 Suit Power.
  @ruin 38_841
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
    for {spell4, id} <- [{57_796, @path_row}, {57_753, @tk_cast_row} | Enum.zip(59_386..59_388, @suit_power_rows)] do
      effect = row(spell4, id)
      assert effect.effectType == 55
      assert AuraEffects.lasting?(effect)
      assert [_ | _] = SpellModifications.from_effect(effect).rows, "row #{id} has no Spell4Modification rows"
    end

    assert Enum.sort(SpellModifications.rows()) == Enum.sort([@path_row, @tk_cast_row | @suit_power_rows])
  end

  test "AMP 277 shortens the path ability cooldown by 17% and leaves other spells alone" do
    unit = holder([{57_796, @path_row}])

    assert spell(@safe_fall).cooldown == 10_000
    assert SpellModifications.modify_spell(spell(@safe_fall), unit).cooldown == 8_300
    assert SpellModifications.modify_spell(spell(@tk_strike), unit) == spell(@tk_strike)
    assert SpellModifications.modify_spell(spell(@safe_fall), %{guid: 1}) == spell(@safe_fall)
  end

  test "Inspirational Charge's Empower casts Telekinetic Strike and Mind Over Body 0.25 s faster" do
    unit = holder([{57_753, @tk_cast_row}])

    for id <- [@tk_strike, @mind_over_body] do
      assert spell(id).cast_time == 1_250
      modified = SpellModifications.modify_spell(spell(id), unit)
      assert modified.cast_time == 1_000
      assert modified.cooldown == spell(id).cooldown
    end
  end

  test "the Suit Power ranks cut Suit Power costs by 2, 4 and 6 percent" do
    assert [%{vital: @suit_power, amount: 40}] = Vital.costs(@ruin, %{guid: 1, properties: %{}, auras: []})

    for {{spell4, id}, factor} <- Enum.zip(Enum.zip(59_386..59_388, @suit_power_rows), [0.98, 0.96, 0.94]) do
      assert [%{vital: @suit_power, amount: amount}] = Vital.costs(@ruin, holder([{spell4, id}]))
      assert_in_delta amount, 40 * factor, 0.001
    end
  end

  test "rows without a tooltip check stay inert; Nano Field's own row keeps its handling" do
    # A legacy "Lower Cast Time - DOT Spells" item row (15 s): x0.05 would not be "lower".
    refute AuraEffects.handles?(row(13_461, 22_305))
    refute SpellModifications.handles?(row(13_461, 22_305))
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
