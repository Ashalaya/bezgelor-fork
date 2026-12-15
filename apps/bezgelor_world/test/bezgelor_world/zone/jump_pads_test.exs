defmodule BezgelorWorld.Zone.JumpPadsTest do
  @moduledoc """
  The hoverboard jump pads (the ramps of the hoverboard courses): each casts the
  jump spell of its apex on a rider who crosses it, and the cast's ServerSpellGo
  carries the ForcedMove row, which the rider's own client turns into the jump
  (docs/research/2026-10-13-leap-landing.md). Behind `:jump_pads`.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Zone.{Creatures, SpeedPads}

  @pads %{
    15 => {82_607, [71_787, 72_040, 72_041]},
    25 => {82_606, [71_786, 72_042, 72_043]},
    50 => {82_554, [71_783, 72_044, 72_045]},
    100 => {82_854, [71_907, 72_046, 72_047]},
    200 => {82_711, [71_793, 72_048, 72_049]}
  }
  @lifty {75_869, 88_619}

  defp jump_row(spell4_id),
    do: Enum.find(Store.get_spell4_effects(spell4_id), &(&1.effectType == 3))

  defp float(bits) do
    <<value::float-32>> = <<bits::32>>
    value
  end

  test "every jump pad casts the jump of its apex" do
    for {apex, {spell, creatures}} <- @pads, creature <- creatures do
      assert %{spell4_id: ^spell, kind: "jump_pad"} = SpeedPads.record(creature)
      assert %{dataBits00: 11, dataBits06: bits} = jump_row(spell)
      assert float(bits) == apex * 1.0
    end

    {creature, spell} = @lifty
    assert %{spell4_id: ^spell, kind: "jump_pad"} = SpeedPads.record(creature)
  end

  test "a player's own cast of a pad's spell lists its jump, whichever pad record names it" do
    player = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :player}

    spells =
      for %{spell4_id: spell} <- Store.list_speed_pads(),
          match?(%{dataBits00: 11}, jump_row(spell)),
          uniq: true,
          do: spell

    # A hoverboard ramp, the Jumpshroom (#981), and the trampolines of the two climbs (#1186).
    for spell <- [82_606, 40_649, 56_989, 56_991, 41_263], do: assert(spell in spells)

    for spell <- spells do
      effect = jump_row(spell)
      target = %{unit: player, flags: 3, effects: []}
      acc = {[target], [], []}

      assert {[%{effects: [%{entry: ^effect}]}], [], []} =
               SupportEffects.apply(3, effect, 1, target, 0, %{id: spell}, player, [], acc)
    end
  end

  test "the pad of the Ungala course reaches as wide as its ramp, not its 1.25 m hit radius" do
    assert SpeedPads.radius(71_786) == 4.0
  end

  test "a jump pad's ForcedMove goes out with the cast, and the server moves nothing itself" do
    caster = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :player}
    target = %{unit: caster, flags: 1, effects: []}

    spells =
      Enum.map(@pads, fn {_apex, {spell, _}} -> spell end) ++ [elem(@lifty, 1)]

    for spell <- spells do
      effect = jump_row(spell)

      assert {[%{effects: [%{entry: ^effect}]}], [], []} =
               SupportEffects.apply(
                 3,
                 effect,
                 1,
                 target,
                 0,
                 %{id: spell},
                 caster,
                 [],
                 {[target], [], []}
               )
    end
  end

  test "the :jump_pads switch leaves the jump pads out and keeps the speed pads" do
    creature = fn guid, id ->
      {guid, %{entity: %{guid: guid, creature_id: id, position: {0.0, 0.0, 0.0}}}}
    end

    creatures = %{
      Creatures.new(22)
      | creatures: Map.new([creature.(1, 71_786), creature.(2, 71_695)])
    }

    ids = fn -> creatures |> SpeedPads.index() |> Enum.map(& &1.creature_id) |> Enum.sort() end

    assert ids.() == [71_695, 71_786]

    Application.put_env(:bezgelor_world, :jump_pads, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :jump_pads) end)

    assert ids.() == [71_695]
  end

  # Trampolines that are not the hoverboard pads' own: the Celestion waterspouts' (36349 on a
  # telegraph target, 38247), the Grimvault jump pad and launch platform (41115, 41143, 41861,
  # 41076: the primary target, cast by a unit), and the Heat Vent's self-knockup (45372, 69482 on
  # the caster). Before the fix their kind 11 row was dropped, so the player never jumped.
  # Sets `:trampoline_jumps_for_all` for one test and puts the configured value back afterwards.
  defp set_trampoline_switch(value) do
    previous = Application.get_env(:bezgelor_world, :trampoline_jumps_for_all)
    Application.put_env(:bezgelor_world, :trampoline_jumps_for_all, value)
    on_exit(fn -> Application.put_env(:bezgelor_world, :trampoline_jumps_for_all, previous) end)
  end

  test "with the switch on, a non-hostile unit's kind 11 row reaches the player it lifts" do
    set_trampoline_switch(true)
    rider = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :player}
    unit = %{guid: 9, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :creature}

    for spell <- [36_349, 38_247, 41_115, 41_143, 41_861, 41_076] do
      effect = jump_row(spell)
      assert %{dataBits00: 11} = effect
      target = %{unit: rider, flags: 2, effects: []}

      acc = {[target], [], []}

      assert {[%{effects: [%{entry: ^effect}]}], [], []} =
               SupportEffects.apply(3, effect, 1, target, 0, %{id: spell}, unit, [], acc)
    end

    # The Heat Vent's 45372 and 69482 are self rows (targetFlags 1): cast by the player they are the
    # player's own row, which is not listed.
    for spell <- [45_372, 69_482] do
      effect = jump_row(spell)
      target = %{unit: rider, flags: 1, effects: []}
      acc = {[target], [], []}

      assert {[%{effects: []}], [], []} =
               SupportEffects.apply(3, effect, 1, target, 0, %{id: spell}, rider, [], acc)
    end
  end

  # #951: a kind 11 row lifts a player from a non-player, non-pet caster that is not hostile to the
  # player, or from a hostile one when the spell does no damage (its own rows and its proxied spells).
  # A player's own rows stay dropped.
  defp faction_rider(faction) do
    %{
      guid: 7,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      type: :player,
      faction: faction,
      reputation: %{}
    }
  end

  defp creature_caster(faction, creature_id) do
    %{
      guid: 9,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      type: :creature,
      faction: faction,
      creature_id: creature_id
    }
  end

  test "a hostile creature's kind 11 row with damage does not lift the player (switch on)" do
    set_trampoline_switch(true)
    rider = faction_rider(167)
    hostile = creature_caster(170, 58_607)
    assert BezgelorWorld.Faction.units_hostile?(hostile, rider)

    # Cataclysm (58607): its damage is in the proxied spell 72612.
    effect = jump_row(58_607)
    target = %{unit: rider, flags: 2, effects: []}
    acc = {[target], [], []}

    assert {[%{effects: []}], [], []} =
             SupportEffects.apply(3, effect, 1, target, 0, %{id: 58_607}, hostile, [], acc)
  end

  test "a hostile creature's kind 11 row without damage lifts the player (switch on)" do
    set_trampoline_switch(true)
    rider = faction_rider(167)
    hostile = creature_caster(170, 58_694)
    assert BezgelorWorld.Faction.units_hostile?(hostile, rider)

    # Falling Icicle (58694): no damage row in it or its proxied spell 41888 (a debuff).
    effect = jump_row(58_694)
    target = %{unit: rider, flags: 2, effects: []}
    acc = {[target], [], []}

    assert {[%{effects: [%{entry: ^effect}]}], [], []} =
             SupportEffects.apply(3, effect, 1, target, 0, %{id: 58_694}, hostile, [], acc)
  end

  test "Shroom Jump (40649) lifts a player of either faction (switch on)" do
    set_trampoline_switch(true)
    effect = jump_row(40_649)
    mushroom = creature_caster(170, 40_649)

    for faction <- [166, 167] do
      rider = faction_rider(faction)
      target = %{unit: rider, flags: 2, effects: []}
      acc = {[target], [], []}

      assert {[%{effects: [%{entry: ^effect}]}], [], []} =
               SupportEffects.apply(3, effect, 1, target, 0, %{id: 40_649}, mushroom, [], acc)
    end
  end

  test "a player's own kind 11 self row does not lift the player (switch on)" do
    set_trampoline_switch(true)
    rider = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :player}

    # Onslaught (47961), a class self row on the caster.
    effect = jump_row(47_961)
    assert %{dataBits00: 11} = effect
    target = %{unit: rider, flags: 1, effects: []}
    acc = {[target], [], []}

    assert {[%{effects: []}], [], []} =
             SupportEffects.apply(3, effect, 1, target, 0, %{id: 47_961}, rider, [], acc)
  end

  test "Shroom Jump (40649) cast by a creature that is not hostile to the player lifts it (switch on)" do
    set_trampoline_switch(true)

    rider = %{
      guid: 7,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      type: :player,
      faction: 166,
      reputation: %{}
    }

    mushroom = %{
      guid: 9,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      type: :creature,
      faction: 170,
      creature_id: 40_649
    }

    refute BezgelorWorld.Faction.units_hostile?(mushroom, rider)

    effect = jump_row(40_649)
    target = %{unit: rider, flags: 2, effects: []}
    acc = {[target], [], []}

    assert {[%{effects: [%{entry: ^effect}]}], [], []} =
             SupportEffects.apply(3, effect, 1, target, 0, %{id: 40_649}, mushroom, [], acc)
  end

  # A spell with several kind 11 rows (Divekick - Bounce, 71951, has six) lifts the player once: the
  # first row in effect order.
  test "a spell with several kind 11 rows lists one, the first in effect order" do
    set_trampoline_switch(true)
    rider = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :player}
    unit = %{guid: 9, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :creature}

    rows =
      Enum.filter(
        Store.get_spell4_effects(71_951),
        &(&1.effectType == 3 and &1.dataBits00 == 11)
      )

    assert length(rows) == 6
    [first | _] = rows

    {[target], [], []} =
      Enum.reduce(rows, {[%{unit: rider, flags: 2, effects: []}], [], []}, fn row, acc ->
        [t] = elem(acc, 0)
        SupportEffects.apply(3, row, 1, t, 0, %{id: 71_951}, unit, [], acc)
      end)

    assert [%{entry: ^first}] = target.effects
  end

  # #981: Shroom Jump (Spell4 40649, Celestion) is a bounce mushroom: its kind 11 row (arc 30 m) is on the
  # primary target, cast by the mushroom on the player who lands on it. It lifts the player with the switch
  # on, and nothing is listed with it off (the six hoverboard pad spells remain).
  test "Shroom Jump (40649, #981) lifts the player who lands on it, and only with the switch on" do
    rider = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :player}
    unit = %{guid: 9, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :creature}
    effect = jump_row(40_649)
    assert %{dataBits00: 11} = effect

    set_trampoline_switch(true)
    target = %{unit: rider, flags: 2, effects: []}
    acc = {[target], [], []}

    assert {[%{effects: [%{entry: ^effect}]}], [], []} =
             SupportEffects.apply(3, effect, 1, target, 0, %{id: 40_649}, unit, [], acc)

    set_trampoline_switch(false)
    target = %{unit: rider, flags: 2, effects: []}
    acc = {[target], [], []}

    assert {[%{effects: []}], [], []} =
             SupportEffects.apply(3, effect, 1, target, 0, %{id: 40_649}, unit, [], acc)
  end

  test "with the trampoline switch off, only the hoverboard pads' own spells lift a player" do
    set_trampoline_switch(false)
    rider = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :player}
    unit = %{guid: 9, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :creature}

    # Trampolines that are not the pads' own, cast by a unit on the rider: nothing is listed.
    for spell <- [36_349, 38_247, 41_115, 41_143, 41_861, 41_076, 45_372, 69_482] do
      effect = jump_row(spell)
      target = %{unit: rider, flags: 2, effects: []}
      acc = {[target], [], []}

      assert {[%{effects: []}], [], []} =
               SupportEffects.apply(3, effect, 1, target, 0, %{id: spell}, unit, [], acc)
    end

    # The hoverboard pads' spell, cast on the rider itself, is still listed.
    spell = 82_554
    effect = jump_row(spell)
    target = %{unit: rider, flags: 1, effects: []}
    acc = {[target], [], []}

    assert {[%{effects: [%{entry: ^effect}]}], [], []} =
             SupportEffects.apply(3, effect, 1, target, 0, %{id: spell}, rider, [], acc)
  end
end
