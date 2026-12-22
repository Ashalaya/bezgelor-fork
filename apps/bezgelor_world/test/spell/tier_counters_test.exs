defmodule BezgelorWorld.Spell.TierCountersTest do
  @moduledoc """
  GitHub #2588: Discharge's fourth tier ("Deal an additional ... technology damage to a foe after landing a
  hit with all ticks", tooltip of Spell4 59979) gave no extra hit, and Emission's eighth tier gave no extra
  heal tick.

  Each tick of the ability casts its counter at the target: Discharge's "T4 Counter" (59980) and Emission's
  "T8 Counter/Heal" (52223). The counter puts a 600 ms Fluff stack on the target (stack cap 3) and has a
  Proxy whose target prerequisite asks for 3 of its own stacks from the same caster (15245, 17058: type 60,
  Equal, 3): then it casts the bonus, 41254 (Discharge's extra damage) or 80392 (Emission's extra heal).
  The prerequisite was read before the tick's own stack, so on the last tick it saw 2 and the bonus never
  came.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Caster

  @discharge_counter 59_980
  @discharge_bonus 41_254
  @emission_counter 52_223
  @emission_bonus 80_392

  defp medic,
    do: %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      class: 4,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }

  # The counter's target: a foe for Discharge, an ally for Emission, holding `stacks` of `counter` from the Medic.
  defp target(counter, stacks, faction) do
    %{
      guid: 0x4000_0001,
      type: :creature,
      entity_type: 0,
      position: {102.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: faction,
      level: 50,
      health: 50_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      vitals: %{},
      auras: [],
      aura_caster_stacks: if(stacks > 0, do: %{{counter, 0x2000_0001} => stacks}, else: %{})
    }
  end

  defp world(units) do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  # The spells that succeed from one cast of the counter (its own and the ones it proxies).
  defp proxied(counter, target) do
    unit = medic()
    {c, actions} = Caster.cast(Caster.new(), %{spell4_id: counter, target_id: target.guid, user_initiated: false}, unit, 0)
    run(c, actions, unit, world([unit, target]), [])
  end

  defp run(_c, [], _unit, _world, ids), do: ids

  defp run(c, [{:schedule, delay, id} | rest], unit, world, ids) do
    {c, more} = Caster.execute(c, id, unit, delay, world)
    run(c, rest ++ more, unit, world, ids)
  end

  defp run(c, [{:spell_success, id, _hit} | rest], unit, world, ids), do: run(c, rest, unit, world, ids ++ [id])
  defp run(c, [_ | rest], unit, world, ids), do: run(c, rest, unit, world, ids)

  test "Discharge: the tick that makes the third stack casts the extra hit" do
    assert @discharge_bonus in proxied(@discharge_counter, target(@discharge_counter, 2, 171))
  end

  test "Discharge: the first and second ticks do not" do
    refute @discharge_bonus in proxied(@discharge_counter, target(@discharge_counter, 0, 171))
    refute @discharge_bonus in proxied(@discharge_counter, target(@discharge_counter, 1, 171))
  end

  test "Emission: the tick that makes the third stack casts the extra heal" do
    assert @emission_bonus in proxied(@emission_counter, target(@emission_counter, 2, 166))
    refute @emission_bonus in proxied(@emission_counter, target(@emission_counter, 1, 166))
  end
end
