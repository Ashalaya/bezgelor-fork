defmodule BezgelorWorld.Spell.XasCannonFlightTest do
  @moduledoc """
  The XAS Retrofitted Cannon's launch in a zone (Spell4 40526; GitHub #935 follow-up). The spell holds
  the player with Disable (100 to 7600 ms) and lists the launch ForcedMove 108600 (kind 3, 200 m
  forward, 4000 ms, a 70 m arc) due at 7000 ms. The client test of 2026-12-10 showed the countdown,
  the launch visual and no movement of the player, and the server had moved its own copy of the
  player at the cast. The zone now flies the held player when the row is due: a ServerEntityCommand
  path for the unit and the player's position at the end.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @pos {500.0, 10.0, 500.0}
  @yaw 0.75
  # (the cannon's facing: not the player's)
  @cannon_yaw 2.5
  @spell 40_526

  setup do
    world_id = 940_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} ->
            send(test, {:sent, System.monotonic_time(:millisecond), opcode, data})

          # (the zone tells the player's own connection to carry it: `Teleport.carried/3`)
          {:server_carried, position, opts} ->
            send(test, {:carried, System.monotonic_time(:millisecond), position, opts})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn) do
    player = %Entity{
      guid: EntityId.player(78),
      type: :player,
      name: "Cannoneer",
      level: 16,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    :ok = Instance.enter(zone, player, %{id: 78, class: 1, level: 16, faction_id: 166}, conn)
  end

  test "the player stays at the cannon for the countdown, then is flown 200 m along the cannon's facing", %{zone: zone, world_id: w} do
    conn = connection()
    enter(zone, conn)
    {:ok, cannon} = CreatureManager.spawn_creature(1, @pos, w)

    :ok =
      Instance.update_creature(zone, cannon, fn c ->
        # (standing still, facing @cannon_yaw: the AI turns an idle creature otherwise)
        c
        |> put_in([:entity, Access.key(:rotation)], {@cannon_yaw, 0.0, 0.0})
        |> Map.put(:ai, BezgelorCore.AI.new(@pos, wander_enabled: false))
      end)

    guid = EntityId.player(78)

    started = System.monotonic_time(:millisecond)
    Instance.cast_spell(zone, guid, %{spell4_id: @spell, client_cast_id: 1, target_id: cannon})

    # Not moved during the countdown (the Disable holds it until 7600 ms).
    Process.sleep(6_000)
    assert {:ok, %{position: @pos}} = Instance.get_entity(zone, guid)

    {x, y, z} = @pos

    assert_receive {:carried, at, {dx, dy, dz}, opts}, 8_000
    # (the zone may run late on a loaded machine, never early)
    assert at - started >= 6_500
    assert %{ms: 4_000, height: 70.0} = Keyword.fetch!(opts, :flight)

    # 200 m (the row's dataBits01) along the way the cannon faces, not the player's (0.75).
    assert_in_delta :math.sqrt((dx - x) * (dx - x) + (dz - z) * (dz - z)), 200.0, 0.01
    assert_in_delta dy, y, 0.01
    yaw = :math.atan2(-(dx - x), -(dz - z))
    cannon_yaw = elem(CreatureManager.get_creature(cannon).entity.rotation, 0)
    assert_in_delta yaw, cannon_yaw, 0.01
    assert_in_delta yaw, @cannon_yaw, 0.01
    assert abs(yaw - @yaw) > 0.5

    assert {:ok, %{position: {ex, ey, ez}}} = Instance.get_entity(zone, guid)
    assert_in_delta ex, dx, 0.01
    assert_in_delta ey, dy, 0.01
    assert_in_delta ez, dz, 0.01
  end
end
