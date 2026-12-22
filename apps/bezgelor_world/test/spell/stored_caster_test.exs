defmodule BezgelorWorld.Spell.StoredCasterTest do
  @moduledoc """
  A periodic aura stores a smaller copy of its caster (`Spell.Unit.storable/1`), and the caster's conditions are
  read on a current one at each tick. A delayed shield heal carries the same smaller copy.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{AuraEffects, Auras, Caster, Prerequisite, SupportEffects, Unit}

  @effect %{id: 1, effectType: 0x01, tickTime: 1_000, durationTime: 8_000, dataBits00: 0}
  @spell %{id: 41_603}
  @row %{id: 10, targetFlags: 2, dataBits00: 0x3F80_0000, tickTime: 1_000, durationTime: 3_000}
  @at {0.0, 0.0, 0.0}

  # A player's spell unit with a creature lookup, as `Zone.Instance.spell_unit/4` builds it.
  defp player_unit(zone) do
    %{
      guid: 100,
      type: :player,
      level: 50,
      creature_near?: fn _creature_id, _position, _range -> Enum.any?(zone) end
    }
  end

  defp creature_target(guid),
    do: %{unit: %{guid: guid, type: :creature, alive?: true, health: 10}, effects: [], flags: 1}

  defp apply_effect(zone, target_guid, effect_id) do
    target = creature_target(target_guid)

    {_targets, [{:apply_aura, ^target_guid, aura}], []} =
      AuraEffects.apply(
        @effect,
        effect_id,
        target,
        0,
        @spell,
        player_unit(zone),
        {[target], [], []}
      )

    # `Caster.execute/5` fills in the cast: a later cast replaces the aura, rows of one cast stand side by side.
    Map.put(aura, :cast_id, effect_id)
  end

  defp functions(term) when is_function(term), do: [term]
  defp functions(%{__struct__: _} = s), do: s |> Map.from_struct() |> functions()
  defp functions(m) when is_map(m), do: m |> Map.values() |> functions()
  defp functions(l) when is_list(l), do: Enum.flat_map(l, &functions/1)
  defp functions(t) when is_tuple(t), do: t |> Tuple.to_list() |> functions()
  defp functions(_), do: []

  test "a periodic aura stores plain data" do
    aura = apply_effect(Map.new(1..50, &{&1, %{guid: &1, auras: %{}}}), 1, 1)

    assert functions(aura) == []
  end

  test "a refreshed aura stores the same caster as the first" do
    zone = Map.new(1..50, &{&1, %{guid: &1, auras: %{}}})
    first = apply_effect(zone, 1, 1)
    {auras, _} = Auras.add(zone[1].auras, first, 100)
    second = apply_effect(put_in(zone[1].auras, auras), 1, 2)

    assert second.periodic.caster == first.periodic.caster
  end

  # A row of a player's cast on `target`, through the cast's own dispatch (`Caster.run_effect/6`).
  defp run_row(effect, spell4, target) do
    caster =
      player_unit(Map.new(1..50, &{&1, %{guid: &1, auras: %{}}}))
      |> Map.merge(%{faction: 167, position: @at})

    {_, actions, _} =
      Caster.run_effect(
        effect,
        spell4,
        caster,
        {[%{unit: target, flags: 255, effects: []}], [], []}
      )

    {caster, actions}
  end

  defp ally,
    do: %{
      guid: 2,
      type: :player,
      faction: 167,
      alive?: true,
      health: 80,
      max_health: 100,
      shield: 20,
      max_shield: 50,
      position: @at
    }

  defp foe,
    do: %{
      guid: 3,
      type: :creature,
      entity_type: 0,
      faction: 166,
      alive?: true,
      health: 80,
      max_health: 100,
      position: @at
    }

  defp stored_by(effect, target) do
    {caster, actions} = run_row(Map.merge(@row, effect), %{id: 200_000}, target)
    assert [aura] = for({:apply_aura, _, %{periodic: _} = aura} <- actions, do: aura)
    assert aura.periodic.caster.guid == caster.guid
    assert aura.periodic.caster.level == caster.level
    aura
  end

  test "a damage over time aura stores plain data" do
    assert functions(stored_by(%{effectType: 0x08}, foe())) == []
  end

  test "a healing over time aura stores plain data" do
    aura = stored_by(%{effectType: 0x0A}, ally())
    assert aura.periodic.kind == :heal
    assert functions(aura) == []
  end

  test "a shield over time aura stores plain data" do
    aura = stored_by(%{effectType: 0x76}, ally())
    assert aura.periodic.kind == :heal_shield
    assert functions(aura) == []
  end

  # Shield Surge's shield heal (Spell4 60329, effect 208359) comes 10 ms after the row before it.
  test "a delayed shield heal carries plain data, and its caster" do
    {:ok, spell4} = BezgelorData.Store.get(:spells, 60_329)
    row = Enum.find(BezgelorData.Store.get_spell4_effects(60_329), &(&1.id == 208_359))
    {caster, actions} = run_row(row, spell4, ally())

    assert [{10, {effect, _, carried, opts} = heal}] =
             for(
               {:impact, ms, 2, [{:resolve_shield_heal, 2, heal}], _} <- actions,
               do: {ms, heal}
             )

    assert functions(heal) == []
    assert carried == Map.delete(caster, :creature_near?)

    # The heal is the same as with the whole caster.
    opts = Keyword.put(opts, :random, fn low, _high -> low end)

    assert SupportEffects.shield_heal_actions(effect, ally(), spell4, carried, opts) ==
             SupportEffects.shield_heal_actions(effect, ally(), spell4, caster, opts)
  end

  test "the stored unit is the unit without the lookup and nothing else" do
    unit = player_unit(%{})
    assert Unit.storable(unit) == Map.delete(unit, :creature_near?)
  end

  # Prerequisite 791: a creature 5468 within range. A proxy row's condition is read on the caster as it is at the
  # tick (`:caster_unit`).
  test "a periodic proxy's creature-in-range condition is read on the live caster" do
    assert Prerequisite.handled?(791)
    stored = Unit.storable(player_unit(%{}))

    periodic = %{
      kind: :proxy,
      spell4_id: 40_931,
      effect: %{dataBits06: 791, dataBits07: 0},
      caster: stored
    }

    aura = %{caster_guid: 100, periodic: periodic}
    victim = %{guid: 1, type: :creature, alive?: true}

    live = fn near? ->
      %{
        guid: 100,
        type: :player,
        position: {0.0, 0.0, 0.0},
        creature_near?: fn id, _position, _range -> near? and id == 5468 end
      }
    end

    assert [{:proxy_tick, 100, %{spell4_id: 40_931}}] =
             Caster.periodic_tick(aura, victim, caster_unit: live.(true))

    assert [] = Caster.periodic_tick(aura, victim, caster_unit: live.(false))
  end
end
