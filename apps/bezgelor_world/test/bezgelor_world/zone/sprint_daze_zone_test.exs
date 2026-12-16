defmodule BezgelorWorld.Zone.SprintDazeZoneTest do
  @moduledoc """
  Taking damage while sprinting (#2206, #2208): Sprint 1316's "Daze on damage" proc casts Daze
  40364 on the sprinting player, whose Endurance then stops refilling, and a hit grants no
  Psi Points to an Esper (nor any other class's Resource1 vital).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorWorld.{CreatureManager, CreatureViewers}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @guid EntityId.player(92)
  @pos {1000.0, 10.0, 1000.0}
  @snowstalker 11_441
  @sprint 1316
  @daze 40_364
  @esper 3
  @resource1 6

  setup do
    world_id = 961_000 + System.unique_integer([:positive])
    {:ok, _pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, _data}} -> send(test, {:sent, opcode})
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp state(zone, key), do: get_in(Instance.spell_state(zone, @guid), [key])
  defp has_aura?(zone, id), do: Enum.any?(state(zone, :auras), &(&1.spell4_id == id))
  defp hurt?(zone) do
    case Instance.get_entity(zone, @guid) do
      {:ok, %{health: health}} -> health < 10_000
      %{health: health} -> health < 10_000
      _ -> false
    end
  end
  defp in_combat?({world_id, instance_id}) do
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
    MapSet.member?(:sys.get_state(pid).players_in_combat, @guid)
  end

  defp vital(zone, vital), do: state(zone, :vitals)[vital]

  defp wait_until(fun, timeout \\ 12_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_wait(fun, deadline)
  end

  defp do_wait(fun, deadline) do
    cond do
      fun.() -> true
      System.monotonic_time(:millisecond) > deadline -> false
      true -> Process.sleep(50) && do_wait(fun, deadline)
    end
  end

  # A Dominion player of `class` in a zone with a hostile Snowstalker that attacks it.
  defp fight(zone, world_id, class) do
    conn = connection()
    {:ok, creature} = CreatureManager.spawn_creature(1, {1008.0, 10.0, 1000.0}, world_id)

    :ok =
      Instance.update_creature(zone, creature, fn c ->
        %{c | entity: %{c.entity | creature_id: @snowstalker, level: 14}, ai: AI.new({1008.0, 10.0, 1000.0}, wander_enabled: false)}
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0})
      end)

    CreatureViewers.add(creature, conn)

    player = %Entity{guid: @guid, type: :player, name: "Tester", level: 14, position: @pos, rotation: {0.5, 0.0, 0.0}, health: 10_000, max_health: 10_000}
    character = %{id: 92, name: "Tester", race: 1, sex: 0, class: class, level: 14, faction_id: 166}
    :ok = Instance.enter(zone, player, character, conn)
    {creature, conn}
  end

  # The creature hits a player about every 2.5 s; a sprint costs 500 Endurance over 5 s. Sprinting from
  # the first hit on, the second one lands during the sprint.
  defp sprint_after_first_hit(zone) do
    assert wait_until(fn -> hurt?(zone) and in_combat?(zone) end), "the creature never hit the player"
    Instance.mobility(zone, @guid, {:sprint, true})
    assert wait_until(fn -> has_aura?(zone, @sprint) end),
           "the sprint never began; auras: #{inspect(Enum.map(state(zone, :auras), & &1.spell4_id))}, vitals: #{inspect(state(zone, :vitals))}"
  end

  test "a creature's hit on a sprinting player Dazes it and the Daze takes its Endurance",
       %{zone: zone, world_id: world_id} do
    fight(zone, world_id, 1)
    sprint_after_first_hit(zone)

    assert wait_until(fn -> has_aura?(zone, @daze) end),
           "no Daze (#{@daze}) after a hit; auras: #{inspect(Enum.map(state(zone, :auras), & &1.spell4_id))}"

    # Daze's 500 Endurance drain ends the sprint; its flat -1.0 regeneration modifier keeps the refill off.
    assert wait_until(fn -> not has_aura?(zone, @sprint) end)
    assert vital(zone, 5) == 0.0
  end

  test "a creature's hit on a sprinting Esper grants no Psi Points", %{zone: zone, world_id: world_id} do
    fight(zone, world_id, @esper)
    sprint_after_first_hit(zone)

    # Through the sprint's ticks (each one a chance for the Warrior's Kinetic Energy row to land) and the
    # next hit and its Daze.
    for _ <- 1..30 do
      Process.sleep(100)
      assert (vital(zone, @resource1) || 0.0) == 0.0
    end

    assert vital(zone, 5) < 500.0, "the sprint never cost any Endurance"
  end
end
