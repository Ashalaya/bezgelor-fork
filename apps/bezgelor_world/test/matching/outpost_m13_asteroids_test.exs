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

  defp trigger(zone, hook, args) do
    %{id: id} = Enum.find(script_list(zone), &(&1.module == OutpostM13Asteroids))
    Instance.scripts(zone, {:trigger, id, hook, args})
  end

  test "after the Exit Panel an asteroid strikes near the player on the surface" do
    zone = m13_zone()
    {x, _y, z} = arrival = OutpostM13.Event.outpost_arrival().position
    _player = enter(zone, connection(), position: arrival, id: 7_801, health: 100_000_000)

    :ok = trigger(zone, :on_public_event_objective, [108, 262, :succeeded, 1])

    assert_action(zone, {:spawn, @hazard, {ax, _, az}, _}, 8_000)
    assert :math.sqrt((ax - x) ** 2 + (az - z) ** 2) <= 10.5
    assert_action(zone, {:cast, _, @strike, :self}, 2_000)
  end

  test "the mine is spared" do
    refute OutpostM13Asteroids.on_surface?(%{alive?: true, position: {-351.0, -540.0, 431.0}})
    assert OutpostM13Asteroids.on_surface?(%{alive?: true, position: {-121.55, -520.33, -158.35}})
    refute OutpostM13Asteroids.on_surface?(%{alive?: false, position: {-121.55, -520.33, -158.35}})
  end
end
