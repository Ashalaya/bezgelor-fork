defmodule BezgelorWorld.Spell.PersonalDmgHealModTest do
  @moduledoc """
  PersonalDmgHealMod (Spell4Effects 151, 145 rows) did nothing. While its aura lasts, the damage or
  healing between the unit and the aura's caster is scaled by the float dataBits02; dataBits00 says
  which, as the tooltips that quote the rows read: 3-5 the physical, technology, magic damage the
  unit deals to the caster; 6-8 the damage the caster deals to the unit; 12 the healing the caster
  gives it.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, Auras, Caster, DamageCalculator}

  @stalker 1
  @foe 2
  @someone_else 3

  # Analyze Weakness (60738): "Mark up to 3 foes for 8s, increasing all damage you deal to them by
  # 20%": three rows, codes 6, 7 and 8, x1.2, on the target.
  @analyze_weakness 60_738

  defp mods(spell4_id, caster, target) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    targets = [%{flags: 2, unit: target, effects: []}, %{flags: 4, unit: target, effects: []}]

    {_targets, actions, _} =
      spell4_id
      |> Store.get_spell4_effects()
      |> Enum.reduce({targets, [], []}, &Caster.run_effect(&1, spell4, caster, &2, %{effect_id: fn -> 1 end}, %{}))

    auras =
      for {:apply_aura, _guid, aura} <- actions, Map.has_key?(aura, :personal_mod), into: %{} do
        {System.unique_integer(), Map.put(aura, :caster_guid, caster.guid)}
      end

    Auras.personal_mods(auras)
  end

  defp unit(guid, :player), do: %{guid: guid, type: :player, health: 100, max_health: 100, faction: 166}
  defp unit(guid, type), do: %{guid: guid, type: type, entity_type: 0, health: 100, max_health: 100, faction: 219, alive?: true}

  test "Analyze Weakness marks its target for 20% more damage of every type from the Stalker, and only from them" do
    mods = mods(@analyze_weakness, unit(@stalker, :player), unit(@foe, :creature))
    assert Enum.sort(Enum.map(mods, & &1.code)) == [6, 7, 8]
    assert Enum.all?(mods, &(&1.caster == @stalker and close?(&1.multiplier, 1.2)))

    foe = Map.put(unit(@foe, :creature), :personal_mods, mods)

    for type <- 1..3 do
      assert_in_delta DamageCalculator.personal_multiplier(%{guid: @stalker}, foe, type), 1.2, 1.0e-6
      assert DamageCalculator.personal_multiplier(%{guid: @someone_else}, foe, type) == 1.0
    end
  end

  test "codes 3-5 scale the damage the marked unit deals to the caster (Weaken, Nerve Induction)" do
    # A foe Weakened by the Engineer (Unsteady Miasma: 3, 4, 5 x0.8) deals 20% less damage to them.
    foe = %{guid: @foe, personal_mods: for(code <- [3, 4, 5], do: %{code: code, caster: @stalker, multiplier: 0.8})}
    assert_in_delta DamageCalculator.personal_multiplier(foe, %{guid: @stalker}, 2), 0.8, 1.0e-6
    assert DamageCalculator.personal_multiplier(foe, %{guid: @someone_else}, 2) == 1.0
  end

  test "Nerve Induction's code 7 raises only technology damage" do
    foe = %{guid: @foe, personal_mods: [%{code: 7, caster: @stalker, multiplier: 1.25}]}
    assert DamageCalculator.personal_multiplier(%{guid: @stalker}, foe, 1) == 1.0
    assert_in_delta DamageCalculator.personal_multiplier(%{guid: @stalker}, foe, 2), 1.25, 1.0e-6
  end

  test "rows limited to some spells (Ruin's dataBits05) are not read" do
    ruin = 59_502 |> Store.get_spell4_effects() |> Enum.find(&(Map.get(&1, :effectType) == 0x97))
    assert Map.get(ruin, :dataBits05) == 760
    assert mods(59_502, unit(@stalker, :player), unit(@foe, :creature)) == []
  end


  test "code 12 raises the healing the caster gives the marked unit (Fusion Probe), not anyone else's" do
    # The Fusion Probe's own heal row (effect 230564, "Recovering ... health every ...s").
    heal = 88_057 |> Store.get_spell4_effects() |> Enum.find(&(Map.get(&1, :effectType) == 10))
    power = %{level: 50, properties: %{2 => 1000.0, 3 => 1000.0, 4 => 1000.0, 5 => 1000.0, 6 => 1000.0, 7 => 5000.0}}
    healer = Map.put(power, :guid, @stalker)
    other = Map.put(power, :guid, @someone_else)
    plain = Map.put(power, :guid, @foe)
    probed = Map.put(plain, :personal_mods, [%{code: 12, caster: @stalker, multiplier: 1.2}])
    rolls = fn 95, 103 -> 100; 1, 10_000 -> 10_000 end

    base = DamageCalculator.heal(healer, plain, heal, random: rolls).adjusted_damage
    assert base > 0
    assert DamageCalculator.heal(healer, probed, heal, random: rolls).adjusted_damage == trunc(base * 1.2)
    assert DamageCalculator.heal(other, probed, heal, random: rolls).adjusted_damage == base
  end

  defp close?(a, b), do: abs(a - b) < 1.0e-6
end
