defmodule BezgelorWorld.Zone.CombatPetCatchUpTest do
  @moduledoc """
  A combat pet (an Engineer bot) that its owner leaves far behind is placed beside the owner
  (report 1344: the Artillerybot can't keep up and gets left behind). Out of combat, a pet more
  than `combat_pet_catch_up_distance` (40 m) from its owner is placed at its place beside the owner
  on the next pet tick. A pet in combat does not jump, nor does a pet that holds a spot (a stay
  stance, a marker).
  Switch: `config :bezgelor_world, combat_pet_catch_up: false` leaves the walk alone.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.Entity
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Pets}

  @owner 0x2000_0001
  # Artillerybot (Exile): the summon spell and its Creature2 (no model info, so it runs at the default pace).
  @artillerybot_summon 42_814
  @artillerybot 59_846

  @owner_far {180.0, 0.0, 100.0}

  defp state do
    entity = %Entity{
      guid: @owner,
      type: :player,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      level: 20
    }

    state = %{
      zone_creatures: Creatures.new(1),
      creature_casters: %{},
      entities: %{@owner => entity},
      player_info: %{@owner => %{connection: self(), character: %{faction_id: 166}, pets: %{}}}
    }

    spec = %{
      effect: %{dataBits00: @artillerybot, durationTime: 0},
      spell4_id: @artillerybot_summon,
      cast_root: 1
    }

    Pets.summon(state, @owner, spec)
  end

  defp pets(state), do: state.player_info[@owner].pets

  # A hostile creature 4 m in front of the owner (the Assist target a pet attacks on the owner's order).
  defp with_foe(state) do
    spawn_def = %{
      creature_id: 2,
      position: [100.0, 0.0, 96.0],
      entity_type: 0,
      faction1: 281,
      faction2: 281,
      stat_overrides: [%{stat_id: 10, value: 20.0}]
    }

    {{:ok, guid}, zone_creatures} = Creatures.spawn_dynamic(state.zone_creatures, spawn_def)
    state = %{state | zone_creatures: zone_creatures}
    {put_in(state.player_info[@owner][:target], guid), guid}
  end

  defp move_owner(state, position),
    do: update_in(state.entities[@owner], &%{&1 | position: position})

  # Where the single pet is at `now`.
  defp pet_position(state, now) do
    [guid] = Map.keys(pets(state))
    CreatureCombat.current_position(state.zone_creatures.creatures[guid], now)
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))

  test "out of combat, a pet 80 m from its owner is placed beside the owner on the next tick" do
    now = System.monotonic_time(:millisecond)
    state = state() |> move_owner(@owner_far)

    {state, _casts} = Pets.tick(state, now)

    assert distance(pet_position(state, now), @owner_far) <= 5.0
  end

  test "out of combat, the pet stays beside the owner on a later tick, not only the first" do
    now = System.monotonic_time(:millisecond)
    state = state() |> move_owner(@owner_far)

    {state, _casts} = Pets.tick(state, now)
    {state, _casts} = Pets.tick(state, now + 1_000)

    assert distance(pet_position(state, now + 1_000), @owner_far) <= 5.0
  end

  test "a stale AI path does not snap a teleported pet back to where the path was" do
    now = System.monotonic_time(:millisecond)
    state = state() |> move_owner(@owner_far)
    [guid] = Map.keys(pets(state))

    # A wander path still on the creature, from the pet's spawn toward the south.
    state =
      update_in(state.zone_creatures.creatures[guid].ai, fn ai ->
        %{
          ai
          | state: :wandering,
            movement_path: [{100.0, 0.0, 100.0}, {100.0, 0.0, 120.0}],
            movement_start_time: now,
            movement_duration: 10_000
        }
      end)

    {state, _casts} = Pets.tick(state, now)
    {state, _casts} = Pets.tick(state, now + 1_000)

    assert distance(pet_position(state, now + 1_000), @owner_far) <= 5.0
  end

  test "a stay pet with its owner 80 m away is not moved at all" do
    now = System.monotonic_time(:millisecond)

    state =
      state() |> then(&Pets.order(&1, @owner, {:stance, 0, 2}, now)) |> move_owner(@owner_far)

    {state, _casts} = Pets.tick(state, now)
    {state, _casts} = Pets.tick(state, now + 1_000)

    # Not placed beside the owner (the catch-up would put it there), on this tick or a later one.
    refute distance(pet_position(state, now + 1_000), @owner_far) <= 5.0
  end

  test "a combat pet does not jump when its owner is far away" do
    now = System.monotonic_time(:millisecond)
    {state, foe} = with_foe(state())
    state = Pets.order(state, @owner, {:command, 0}, now)
    state = move_owner(state, @owner_far)

    {state, _casts} = Pets.tick(state, now)

    assert Enum.any?(Map.values(pets(state)), &(&1.attack == foe))
    refute distance(pet_position(state, now), @owner_far) <= 5.0
  end

  test "the switch off (combat_pet_catch_up: false) leaves the walk alone" do
    old = Application.get_env(:bezgelor_world, :combat_pet_catch_up)
    Application.put_env(:bezgelor_world, :combat_pet_catch_up, false)

    try do
      now = System.monotonic_time(:millisecond)
      state = state() |> move_owner(@owner_far)
      {state, _casts} = Pets.tick(state, now)

      refute distance(pet_position(state, now), @owner_far) <= 5.0
    after
      if old == nil,
        do: Application.delete_env(:bezgelor_world, :combat_pet_catch_up),
        else: Application.put_env(:bezgelor_world, :combat_pet_catch_up, old)
    end
  end
end
