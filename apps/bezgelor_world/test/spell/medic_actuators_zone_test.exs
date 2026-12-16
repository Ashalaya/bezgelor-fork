defmodule BezgelorWorld.Spell.MedicActuatorsZoneTest do
  @moduledoc """
  The Medic's Actuators and the in-combat gate on its builder in a real zone
  instance (the real spell pipeline and creature AI):

    * a Medic enters with Actuators full and gets one back out of combat, none
      while in combat (`Zone.PlayerResources`, `Spell.Vital`);
    * Discharge builds Power Charge stacks only in combat: Power Charge's
      Spell4Effects row carries the caster-persistence prerequisite 903
      (Prerequisite type 28, InCombat); the stacks are kept while it holds and
      removed with reason `:persistence` when the player leaves combat.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @pos {1000.0, 10.0, 1000.0}
  # The Medic's Discharge (Spell4Base, level 1) and its Power Charge (Spell4).
  @discharge 38_201
  @power_charge 42_569
  # Vital Resource1: a Medic's Actuators.
  @actuators 6

  @moduletag timeout: 120_000

  setup do
    world_id = 940_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Medic"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  defp pid(zone), do: Instance.via_tuple(elem(zone, 0), elem(zone, 1))

  defp vitals(zone, guid), do: Map.get(Instance.spell_state(zone, guid), :vitals, %{})

  defp stacks(zone, guid) do
    zone
    |> Instance.spell_state(guid)
    |> Map.get(:auras, [])
    |> Enum.count(&(&1.spell4_id == @power_charge))
  end

  defp in_combat?(zone, guid), do: MapSet.member?(zone_state(zone).players_in_combat, guid)

  # Empty the player's Actuators, as a few casts would.
  defp empty_actuators(zone, guid) do
    :sys.replace_state(pid(zone), fn state ->
      update_in(state.player_info[guid][:vitals], &Map.put(&1, @actuators, 0.0))
    end)
  end

  test "a Medic starts full, refills out of combat and not in combat", ctx do
    player = enter_player(ctx.zone, 1, class: 4, position: @pos, health: 100_000)

    # Full on entry (the pool is 4).
    assert vitals(ctx.zone, player)[@actuators] == 4.0

    empty_actuators(ctx.zone, player)
    refute in_combat?(ctx.zone, player)

    # One Actuator per 1.5 s out of combat (the zone regenerates every 500 ms).
    eventually(
      fn -> Map.get(vitals(ctx.zone, player), @actuators, 0.0) >= 1.0 end,
      6_000,
      "no Actuator came back out of combat"
    )

    # In combat, none comes back.
    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 6.0), health: 1_000_000)
    Instance.creature_enter_combat(ctx.zone, creature, player)
    eventually(fn -> in_combat?(ctx.zone, player) end)

    empty_actuators(ctx.zone, player)
    Process.sleep(4_000)
    assert vitals(ctx.zone, player)[@actuators] == 0.0, "Actuators refilled in combat"

    assert_consistent(ctx.zone)
  end

  test "a Power Charge stack is built in combat and goes on leaving it; none out of combat", ctx do
    player = enter_player(ctx.zone, 2, class: 4, position: @pos, health: 100_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 6.0), health: 1_000_000)

    # Out of combat: Discharge builds no stack.
    refute in_combat?(ctx.zone, player)
    cast(ctx.zone, player, @discharge, creature, 1)
    Process.sleep(3_500)
    assert stacks(ctx.zone, player) == 0, "a stack was built out of combat"

    # In combat: the channel's pulses build Power Charge stacks.
    Instance.creature_enter_combat(ctx.zone, creature, player)
    eventually(fn -> in_combat?(ctx.zone, player) end)
    cast(ctx.zone, player, @discharge, creature, 2)

    eventually(
      fn -> stacks(ctx.zone, player) > 0 end,
      8_000,
      "no Power Charge stack in combat"
    )

    # Leaving combat: gate 903 stops holding and the stacks go for persistence.
    # The creature gives up the fight (evades) and drops its threat list.
    :ok =
      Instance.update_creature(ctx.zone, creature, fn c ->
        %{c | ai: BezgelorCore.AI.start_evade(c.ai)}
        |> Map.put(:leash_position, ahead(@pos, 0.0, 60.0))
      end)

    eventually(fn -> not in_combat?(ctx.zone, player) end, 15_000, "never left combat")

    eventually(
      fn -> stacks(ctx.zone, player) == 0 end,
      5_000,
      "Power Charge stacks stayed after leaving combat"
    )

    assert_consistent(ctx.zone)
  end
end
