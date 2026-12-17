defmodule BezgelorWorld.Zone.WoundedUnitsTest do
  @moduledoc """
  Units there to be healed (`Zone.WoundedUnits`). A Healing Hand (6575, production report
  1008): "Heal Injured Radiant Guards around Vigilant's Stand" failed with "Target requirements
  not met". The guards' medkit 34519 needs its target below 100% health (Spell4
  targetBeginInnateRequirement 1, value 100, eval 8), which the client checks before it sends the
  cast, and the guards stood at full health. Needs the client tables extracted with the target
  requirement (`extract_game_data.py --only Spell4Casting`).
  """
  # Viewer registry is shared.
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{Creatures, WoundedUnits}

  # The four Injured Radiant Guards of objective 10358.
  @guards [30_616, 30_617, 30_619, 30_621]

  setup do
    on_exit(fn -> CreatureViewers.remove_all(self()) end)
    :ok
  end

  defp now, do: System.monotonic_time(:millisecond)

  # As the designed spawns place them (DesignedSpawns: level only, no captured health).
  defp spawn_guard(creature_id, cs \\ Creatures.new(22)) do
    {{:ok, guid}, cs} =
      Creatures.spawn_dynamic(cs, %{
        creature_id: creature_id,
        position: [-3293.0, -791.5, -3823.2],
        respawn_time_ms: 60_000,
        stat_overrides: [%{stat_id: 10, value: 7.0}]
      })

    {guid, cs}
  end

  test "the medkit needs its guard below full health, and the extract says so" do
    assert %{
             targetBeginInnateRequirement: 1,
             targetBeginInnateRequirementValue: 100,
             targetBeginInnateRequirementEval: 8
           } = Store.get_spell4_casting(34_519)

    for guard <- @guards, do: assert(WoundedUnits.threshold(guard) == 100, "creature #{guard}")
  end

  test "an Injured Radiant Guard spawns wounded, at half its health" do
    for guard <- @guards do
      {guid, cs} = spawn_guard(guard)
      %{entity: %{health: health, max_health: max}} = Creatures.get(cs, guid, now())
      assert max > 0
      assert health < max, "creature #{guard}: #{health} of #{max}"
      assert health == div(max, 2)
    end
  end

  test "a heal credits the player but leaves the guard wounded for the next one" do
    {guid, cs} = spawn_guard(30_616)
    %{entity: %{health: wounded, max_health: max}} = Creatures.get(cs, guid, now())

    {health, cs} = Creatures.heal(cs, guid, max)
    assert health == wounded
    assert Creatures.get(cs, guid, now()).entity.health < max
  end

  test "it respawns wounded" do
    {guid, cs} = spawn_guard(30_616)
    %{entity: %{health: wounded}} = Creatures.get(cs, guid, now())

    {{:ok, :killed, _}, cs} = Creatures.damage(cs, guid, 0x2000_0001, 1_000_000, now())
    cs = Creatures.respawn(cs, guid)
    assert Creatures.get(cs, guid, now()).entity.health == wounded
  end

  test "a captured health is kept, and a unit with no such activation is at full health" do
    # A Radiant Legionnaire of Illium whose activate spell has the same requirement, captured at
    # the full health of its kind (stat 0).
    {{:ok, guid}, cs} =
      Creatures.spawn_dynamic(Creatures.new(22), %{
        creature_id: 40_611,
        position: [0.0, 0.0, 0.0],
        stat_overrides: [%{stat_id: 0, value: 1578.0}, %{stat_id: 10, value: 7.0}]
      })

    %{entity: %{health: health, max_health: max}} = Creatures.get(cs, guid, now())
    assert health == max

    # Guardian Villos (30343), A Healing Hand's neighbour at Lightreach: no activate spell.
    {guid, cs} = spawn_guard(30_343, cs)
    %{entity: %{health: health, max_health: max}} = Creatures.get(cs, guid, now())
    assert health == max
    assert WoundedUnits.threshold(30_343) == nil
  end

  # Issue 2423: a unit a public event objective's text says to heal (Infestation's objective 231,
  # "Use medicine to heal $m(creature=23837)") stands wounded at a quarter of its health, and a heal
  # takes it to its maximum.
  test "a unit an objective's text says to heal spawns at a quarter of its health, and a heal fills it" do
    assert BezgelorData.PublicEvents.heal_target?(23_837)

    {guid, cs} = spawn_guard(23_837)
    %{entity: %{health: wounded, max_health: max}} = Creatures.get(cs, guid, now())
    assert wounded == div(max, 4)

    assert {max, cs} = Creatures.heal(cs, guid, max)
    assert Creatures.get(cs, guid, now()).entity.health == max
  end

  test "a unit no objective's text names is at full health" do
    refute BezgelorData.PublicEvents.heal_target?(30_343)

    {guid, cs} = spawn_guard(30_343)
    %{entity: %{health: health, max_health: max}} = Creatures.get(cs, guid, now())
    assert health == max
  end
end
