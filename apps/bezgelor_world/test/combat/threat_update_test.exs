defmodule BezgelorWorld.Combat.ThreatUpdateTest do
  @moduledoc """
  ServerEntityThreatUpdate (0x090A) in a real zone instance: a creature that takes a new target
  tells its viewers with ServerEntityTargetUnit (0x0908) and then 0x090A for the same target, both
  with its threat (a 0 would erase the client's entry, and with it the creature's hostility to the
  player: `neutral_disposition_test.exs`). When it evades: both with target 0, then a 0x090A with
  threat 0 for each player it held threat against. A creature that targets nobody sends none.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  # Beyond aggro range (so only the test starts a fight) and inside the leash.
  @player_pos {1025.0, 10.0, 1000.0}
  @target_unit :server_entity_target_unit
  @threat_update :server_entity_threat_update

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    conn = connection(1)
    one = enter_player(zone, 1, position: @player_pos, connection: conn)
    creature = spawn_creature(world_id, @pos, health: 5_000)
    # A fixed unit that does not swing: no movement, no threat timeout, and no threat but what
    # the test gives it.
    :ok =
      Instance.update_creature(zone, creature, fn c ->
        c |> Map.put(:script_flags, %{stationary: true}) |> Map.put(:auto_attack, false)
      end)

    view(creature, conn)
    zone_state(zone)
    flush_sent()
    {:ok, zone: zone, one: one, creature: creature}
  end

  # The 0x0908 and 0x090A packets player 1 received within `ms`, in order.
  defp target_packets(ms) do
    for {op, data} <- collect(ms, 1), op in [@target_unit, @threat_update], do: {op, data}
  end

  test "a new target: 0x0908, then 0x090A for the same target with the same threat", ctx do
    %{zone: zone, one: one, creature: creature} = ctx
    :ok = Instance.creature_enter_combat(zone, creature, one)

    assert [
             {@target_unit, <<^creature::little-32, ^one::little-32, threat::little-32>>},
             {@threat_update, update}
           ] =
             target_packets(1_000)

    assert threat > 0
    assert update == <<creature::little-32, one::little-32, threat::little-32>>
  end

  test "a creature nobody fights targets nobody and sends no 0x090A", %{zone: zone} do
    zone_state(zone)
    assert target_packets(1_000) == []
  end

  test "more threat from its own target sends no further 0x090A", ctx do
    %{zone: zone, one: one, creature: creature} = ctx
    :ok = Instance.creature_enter_combat(zone, creature, one)
    assert [{@target_unit, _}, {@threat_update, _}] = target_packets(1_000)

    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, one, 50)
    assert target_packets(1_000) == []
  end

  test "evading: target 0 in 0x0908 and 0x090A, then threat 0 for its target", ctx do
    %{zone: zone, one: one, creature: creature} = ctx
    :ok = Instance.creature_enter_combat(zone, creature, one)
    assert [{@target_unit, _}, {@threat_update, _}] = target_packets(1_000)

    :ok = Instance.update_creature(zone, creature, &put_in(&1.ai.threat_table, %{}))

    assert [
             {@target_unit, <<^creature::little-32, 0::little-32, _::binary>>},
             {@threat_update, update},
             {@threat_update, forget}
           ] =
             target_packets(1_500)

    assert update == <<creature::little-32, 0::little-32, 0::little-32>>
    assert forget == <<creature::little-32, one::little-32, 0::little-32>>
  end
end
