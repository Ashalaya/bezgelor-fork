defmodule BezgelorWorld.Zone.TrapSearchCostTest do
  @moduledoc """
  An armed trap looks for a foe on every creature tick, four times a second. It must build no spell unit for a
  creature outside its reach, and not its owner's when nothing is in reach.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}

  import BezgelorWorld.Test.CallCount

  @character_id 4612
  @pos {100.0, 0.0, 100.0}
  @radius 5.0

  # A running zone with one player, its state taken out of the process, with an armed trap of the player's
  # 30 m from it and `creatures` units (Creature2 2) `distance` metres from the trap.
  defp zone_state(creatures, distance) do
    world_id = 965_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    guid = EntityId.player(@character_id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: "Tester",
      level: 16,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 900,
      max_health: 900
    }

    character = %BezgelorDb.Schema.Character{
      id: @character_id,
      name: "Tester",
      class: 3,
      race: 1,
      level: 16,
      total_xp: 40_000,
      faction_id: 167
    }

    connection = spawn_link(fn -> Process.sleep(:infinity) end)
    :ok = Instance.enter({world_id, 1}, player, character, connection)
    state = :sys.get_state(Instance.via_tuple(world_id, 1))
    InstanceSupervisor.stop_instance(world_id, 1)

    at = {130.0, 0.0, 100.0}

    zone_creatures =
      Enum.reduce(1..creatures//1, state.zone_creatures, fn _, cs ->
        {{:ok, _}, cs} = Creatures.spawn(cs, 2, {130.0 + distance, 0.0, 100.0})
        cs
      end)

    trap = %{
      guid: 999,
      owner: guid,
      position: at,
      radius: @radius,
      prerequisite: 0,
      # (Monotonic time can be negative.)
      armed_at: System.monotonic_time(:millisecond) - 1,
      expires_at: nil,
      spell4_id: 33_368,
      source_spell4_id: 33_366
    }

    Map.merge(state, %{zone_creatures: zone_creatures, traps: %{999 => trap}})
  end

  # One tick between idle ticks.
  defp tick(state),
    do: Instance.handle_info({:creature_tick_run, 1, System.monotonic_time(:microsecond)}, state)

  test "creatures just outside its reach are not built" do
    # Inside the search (reach plus 2 m) and outside the reach plus their hit radius.
    distance = @radius + 1.9
    assert Unit.hit_radius(2) < 1.9
    state = zone_state(20, distance)

    {{:noreply, after_tick}, built} = calls({Unit, :from_creature, 1}, fn -> tick(state) end)

    assert after_tick.traps == state.traps
    assert built == 0
  end

  test "the owner's unit is not built when nothing is in reach" do
    state = zone_state(0, 0.0)

    {{:noreply, _}, built} = calls({Unit, :from_player, 6}, fn -> tick(state) end)

    assert built == 0
  end
end
