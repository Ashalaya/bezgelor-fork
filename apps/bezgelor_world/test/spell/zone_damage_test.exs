defmodule BezgelorWorld.Spell.ZoneDamageTest do
  @moduledoc """
  End to end in a zone: a player casts Kick at a hostile creature of the same
  zone instance; the creature loses health, its viewers are told, and a
  killing blow kills it.
  """
  # Uses the shared viewer registry.
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId, Telegraph}
  alias BezgelorWorld.{CreatureManager, CreatureViewers}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @pos {500.0, 10.0, 500.0}
  @yaw 0.75

  setup do
    world_id = 930_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  # A creature 4 units in front of the player, made hostile (faction 171).
  defp hostile_creature(world_id, health) do
    position = Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, 4.0)
    {:ok, guid} = CreatureManager.spawn_creature(1, position, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        c
        # No deflect or glance rolls: the creature's real stats include small chances.
        |> Map.put(
          :entity,
          Map.put(%{c.entity | health: health}, :properties, %{
            33 => 0.0,
            101 => 0.0,
            58 => 0.0,
            164 => 0.0
          })
        )
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0})
      end)

    guid
  end

  # Forwards each packet the zone sends this "connection".
  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, _data}} -> send(test, {:sent, opcode})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn) do
    player = %Entity{
      guid: EntityId.player(77),
      type: :player,
      name: "Hitter",
      level: 3,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    :ok =
      Instance.enter(zone, player, %{id: 77, class: 1, level: 3, faction_id: 166}, conn)
  end

  defp kick(zone, n),
    do:
      Instance.cast_spell(zone, EntityId.player(77), %{spell4_base_id: 38017, client_cast_id: n})

  test "Kick damages the creature and its viewers see the health drop", %{zone: zone, world_id: w} do
    conn = fake_connection()
    guid = hostile_creature(w, 250)
    CreatureViewers.add(guid, conn)
    enter(zone, conn)

    kick(zone, 1)

    assert_receive {:sent, :server_spell_start}
    assert_receive {:sent, :server_spell_cooldown_start}
    assert_receive {:sent, :server_entity_health_update}
    assert_receive {:sent, :server_spell_go}

    creature = CreatureManager.get_creature(guid)
    assert creature.entity.health < 250
    refute_receive {:sent, :server_entity_death_state}
    CreatureViewers.remove(guid, conn)
  end

  # No database here, so no equipped weapon: the Warrior's default attack is the
  # unarmed punch (26434), which damages the selected (primary) target.
  test "the default attack hits the selected target", %{zone: zone, world_id: w} do
    conn = fake_connection()
    guid = hostile_creature(w, 250)
    CreatureViewers.add(guid, conn)
    enter(zone, conn)

    Instance.set_target(zone, EntityId.player(77), guid)
    Instance.default_attack(zone, EntityId.player(77))

    assert_receive {:sent, :server_spell_start}
    assert_receive {:sent, :server_entity_health_update}
    assert_receive {:sent, :server_spell_go}
    assert CreatureManager.get_creature(guid).entity.health < 250

    # Without a target the punch hits nothing.
    Instance.set_target(zone, EntityId.player(77), 0)
    Process.sleep(1_100)
    Instance.default_attack(zone, EntityId.player(77))
    assert_receive {:sent, :server_spell_go}
    refute_receive {:sent, :server_entity_health_update}, 200
    CreatureViewers.remove(guid, conn)
  end

  # A second press inside the global cooldown is queued and cast when it ends,
  # not rejected ("You can't do that yet" in the client).
  test "a press during the global cooldown is cast when it ends", %{zone: zone} do
    conn = fake_connection()
    enter(zone, conn)

    relentless = fn n ->
      Instance.cast_spell(zone, EntityId.player(77), %{spell4_base_id: 18309, client_cast_id: n})
    end

    relentless.(1)
    relentless.(2)

    # Each Relentless Strikes cast starts 32078, which proxies 70033: two starts.
    for _ <- 1..4, do: assert_receive({:sent, :server_spell_start}, 1_500)
    refute_received {:sent, :server_spell_cast_result}
  end

  # Relentless Strikes' hit proxies 53865 at the creature it hit; 53865's
  # VitalModifier on its caster builds 180 Kinetic Energy, which the client is
  # told (Stat Resource1). Rampage needs 250: refused before, castable after two.
  test "Relentless Strikes builds Kinetic Energy, which Rampage needs", %{zone: zone, world_id: w} do
    test = self()

    conn =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    guid = hostile_creature(w, 100_000)
    enter(zone, conn)
    player = EntityId.player(77)

    rampage = fn n ->
      Instance.cast_spell(zone, player, %{spell4_base_id: 37968, client_cast_id: n})
    end

    relentless = fn n ->
      Instance.cast_spell(zone, player, %{spell4_base_id: 18309, client_cast_id: n})
    end

    kinetic_energy = fn value ->
      BezgelorProtocol.ClientOracle.encode(
        BezgelorProtocol.Packets.World.ServerEntityStatUpdateFloat,
        %BezgelorProtocol.Packets.World.ServerEntityStatUpdateFloat{
          unit_id: player,
          stat: 3,
          value: value
        }
      )
    end

    rampage.(1)
    assert_receive {:sent, :server_spell_cast_result, _}

    relentless.(2)
    first = kinetic_energy.(180.0)
    assert_receive {:sent, :server_entity_stat_update_float, ^first}, 1_000

    # The second press is Relentless Strikes 2 (after the 750 ms global cooldown).
    relentless.(3)
    second = kinetic_energy.(360.0)
    assert_receive {:sent, :server_entity_stat_update_float, ^second}, 2_000

    Process.sleep(800)

    flush = fn flush ->
      receive do
        {:sent, _, _} -> flush.(flush)
      after
        0 -> :ok
      end
    end

    flush.(flush)
    rampage.(4)
    assert_receive {:sent, :server_spell_start, _}, 1_000
    refute_received {:sent, :server_spell_cast_result, _}
    assert CreatureManager.get_creature(guid).entity.health < 100_000
  end

  test "a killing blow kills the creature", %{zone: zone, world_id: w} do
    conn = fake_connection()
    guid = hostile_creature(w, 5)
    CreatureViewers.add(guid, conn)
    enter(zone, conn)

    kick(zone, 1)

    assert_receive {:sent, :server_entity_health_update}
    assert_receive {:sent, :server_entity_death_state}
    assert_receive {:sent, :server_spell_go}

    creature = CreatureManager.get_creature(guid)
    assert creature.entity.health == 0
    assert creature.ai.state == :dead
    CreatureViewers.remove(guid, conn)
  end
end
