defmodule BezgelorWorld.Matching.OutpostM13AsteroidsTest do
  @moduledoc """
  Outpost M-13's surface in a real zone instance (ScriptCase): once the Exit Panel
  has set the group down (262 succeeded), asteroids fall near a player on the
  surface (Creature2 30936 casts Spell4 34578), none near one in the mine
  (`BezgelorWorld.Scripts.OutpostM13Asteroids`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Scripts.{OutpostM13, OutpostM13Asteroids}

  @hazard 30_936
  @strike 34_578

  defp m13_zone,
    do:
      start_zone(
        scripts: [
          {:map, :all, OutpostM13, nil},
          {:map, :all, OutpostM13Asteroids, nil},
          {:public_event, [108], OutpostM13.Event, nil}
        ]
      )

  defp fire(zone, hook, args, module \\ OutpostM13Asteroids) do
    %{id: id} = Enum.find(script_list(zone), &(&1.module == module))
    Instance.scripts(zone, {:trigger, id, hook, args})
  end

  test "after the Exit Panel an asteroid strikes near the player on the surface" do
    zone = m13_zone()
    {x, _y, z} = arrival = OutpostM13.Event.outpost_arrival().position
    _player = enter(zone, connection(), position: arrival, id: 7_801, health: 100_000_000)

    :ok = fire(zone, :on_public_event_objective, [108, 262, :succeeded, 1])

    assert_action(zone, {:spawn, @hazard, _, _}, 8_000)
    {ax, _, az} = Enum.find_value(actions(zone), fn {_, {:spawn, @hazard, at, _}} -> at; _ -> nil end)
    assert :math.sqrt((ax - x) ** 2 + (az - z) ** 2) <= 10.5
    assert_action(zone, {:cast, _, @strike, :self}, 2_000)
  end

  test "once on the surface, a player who comes into the map wears the helmet in the low gravity" do
    zone = m13_zone()
    :ok = fire(zone, :on_public_event_objective, [108, 262, :succeeded, 1], OutpostM13)

    # (the teleport down takes a player out of the map and back in: they arrive here)
    _ = enter(zone, connection(), position: OutpostM13.Event.outpost_arrival().position, id: 7_804, health: 100_000_000)
    player = player_guid(7_804)
    assert_action(zone, {:apply_aura, ^player, 34_077}, 3_000)
    assert_action(zone, {:apply_aura, ^player, 30_398}, 3_000)
  end

  test "before the surface a player who comes in gets neither" do
    zone = m13_zone()
    _ = enter(zone, connection(), position: {9687.39, -928.88, 5036.08}, id: 7_805, health: 100_000_000)
    player = player_guid(7_805)
    Process.sleep(300)
    refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^player, s}} when s in [34_077, 30_398], &1))
  end

  test "a broken Hive Pod lets out a Rescued Miner where it stood" do
    zone = m13_zone()
    at = {-364.0, -540.0, 383.0}
    _player = enter(zone, connection(), position: at, id: 7_803, health: 100_000_000)
    pod = %{type: :creature, creature_id: 23_514, guid: 900_002, position: at}

    :ok = fire(zone, :on_unit_death, [pod, nil], OutpostM13)
    assert eventually(fn -> length(creatures_of(zone, 23_571, at, 1.0)) == 1 end, 5_000)
  end

  test "a searched dead miner wakes one to three Infector Embryos, once" do
    zone = m13_zone()
    at = {-230.0, -503.0, 121.0}
    _player = enter(zone, connection(), position: at, id: 7_802, health: 100_000_000)
    player = %{guid: player_guid(7_802)}
    embryos = fn -> length(creatures_of(zone, 29_703, at, 50.0)) end
    miner = %{creature_id: 29_512, guid: 900_001, position: at}

    :ok = fire(zone, :on_activate, [player, miner, :activate], OutpostM13)
    assert eventually(fn -> embryos.() in 1..3 end, 5_000)
    woken = embryos.()

    # The same miner searched again wakes nothing more.
    :ok = fire(zone, :on_activate, [player, miner, :activate], OutpostM13)
    Process.sleep(200)
    assert embryos.() == woken
  end

  test "the mine is spared" do
    refute OutpostM13Asteroids.on_surface?(%{alive?: true, position: {-351.0, -540.0, 431.0}})
    assert OutpostM13Asteroids.on_surface?(%{alive?: true, position: {-121.55, -520.33, -158.35}})
    refute OutpostM13Asteroids.on_surface?(%{alive?: false, position: {-121.55, -520.33, -158.35}})
  end
end
