defmodule BezgelorWorld.Spell.AugmentedBladeZoneTest do
  @moduledoc """
  Augmented Blade (Warrior, Spell4Base 30896; GitHub #2142). Turned on, it puts on "ON - Proxy KE Drain" (79753),
  which drains Kinetic Energy and builds "Kinetic Rage Stack" (79757). Its Proc row (trigger 87, a vital changed)
  casts the "Spell Remove" (57357) when the Warrior's Kinetic Energy falls below 250 (Prerequisite 37374). The Spell
  Remove, as a second press does, takes the buff off and casts the "Stack Removal" (82838), which takes a stack
  every 500 ms while the Warrior has stacks it put on itself (caster persistence 38758). The report: with no energy
  left it stayed on, and its stacks and their visual stayed for good.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @press %{spell4_base_id: 30_896, tier: 1, target_id: 0, client_cast_id: 0}
  @on 79_753
  @stack 79_757

  setup do
    {zone, _world_id} = start_zone()
    guid = enter_player(zone, 81, class: 1, level: 10)
    collect(300)
    {:ok, zone: zone, guid: guid}
  end

  defp auras(zone, guid), do: Enum.map(Instance.spell_state(zone, guid)[:auras] || [], & &1.spell4_id)

  defp kinetic_energy(zone, guid, amount) do
    :sys.replace_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), fn state ->
      update_in(state.player_info[guid][:vitals], &Map.put(&1 || %{}, 6, amount))
    end)
  end

  test "it turns itself off when Kinetic Energy runs low, and its stacks go", %{zone: zone, guid: guid} do
    kinetic_energy(zone, guid, 300.0)
    Instance.cast_spell(zone, guid, @press)
    collect(2_000)
    assert @stack in auras(zone, guid)

    collect(5_000)
    refute @on in auras(zone, guid)
    refute @stack in auras(zone, guid)
  end

  test "turned off by a second press, its stacks go", %{zone: zone, guid: guid} do
    kinetic_energy(zone, guid, 1_000.0)
    Instance.cast_spell(zone, guid, @press)
    collect(2_000)
    assert @on in auras(zone, guid)
    assert @stack in auras(zone, guid)

    Instance.cast_spell(zone, guid, @press)
    collect(3_000)
    refute @on in auras(zone, guid)
    refute @stack in auras(zone, guid)
  end
end
