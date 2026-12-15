defmodule BezgelorWorld.Spell.PeriodicProxyPrerequisiteTest do
  @moduledoc """
  A periodic Proxy row's caster prerequisite (dataBits06) holds on every tick (#2208). Sprint 1316's
  row ticks "Warrior - Kinetic Drive - Add Cell" (40931) behind prerequisite 24579: class Warrior,
  under spell 59197, in combat.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Caster

  @guid 536_871_004
  @sprint_row %{dataBits06: 24_579, dataBits07: 0}
  @aura %{caster_guid: @guid, periodic: %{kind: :proxy, spell4_id: 40_931, effect: @sprint_row}}

  defp unit(overrides),
    do: Map.merge(%{guid: @guid, alive?: true, class: 1, level: 14, auras: [59_197], in_combat?: true}, Map.new(overrides))

  defp ticks(caster) do
    Caster.periodic_tick(@aura, unit(%{}), caster_unit: caster)
  end

  test "a Warrior in combat under the stance ticks the proxy" do
    assert [{:proxy_tick, @guid, %{spell4_id: 40_931}}] = ticks(unit(%{}))
  end

  test "an Esper does not" do
    assert [] = ticks(unit(class: 3))
  end

  test "neither does a Warrior out of combat or without the stance" do
    assert [] = ticks(unit(in_combat?: false))
    assert [] = ticks(unit(auras: []))
  end

  test "a caster that has left the zone does not hold the tick back" do
    assert [{:proxy_tick, @guid, _}] = Caster.periodic_tick(@aura, unit(%{}), [])
  end

  test "a row with no condition ticks for anyone" do
    aura = put_in(@aura.periodic.effect, %{})
    assert [{:proxy_tick, @guid, _}] = Caster.periodic_tick(aura, unit(%{}), caster_unit: unit(class: 3))
  end

  # 20118 (type 50) is the caster prerequisite of "Spellslinger - D+S - Series B1" 56718's row.
  test "a condition the server has no rule for does not hold the tick back" do
    refute BezgelorWorld.Spell.Prerequisite.handled?(20_118)
    aura = put_in(@aura.periodic.effect, %{dataBits06: 20_118, dataBits07: 0})
    assert [{:proxy_tick, @guid, _}] = Caster.periodic_tick(aura, unit(%{}), caster_unit: unit(%{}))
  end
end
