defmodule BezgelorWorld.Combat.LarallenSentinelTest do
  @moduledoc """
  The Larallen Sentinel (Creature2 47027, Ellevar, world 22): a level 11 group bounty target that
  patrols spline 14300 (mode 8, 3 m/s) through the Larallen Lowlands. Reports 803, 1221 and 1250:
  it "moves through the air and through rocks", "evades as soon as it is pulled" and stands
  "frozen where it neither attacks nor can be attacked".

  End to end in a world 22 zone instance: the captured spawn on its patrol, a level 11 Dominion
  player hit it from range where it is, and the fight that follows.
  """
  use BezgelorDb.DataCase

  # A world 22 zone loads thousands of spawns; on a busy machine that takes a while.
  @moduletag timeout: 240_000

  import BezgelorWorld.CombatCase, only: [enter_player: 3, creature: 2, player: 2]
  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorData.Terrain
  alias BezgelorWorld.Zone.{CreatureCombat, Instance, InstanceSupervisor}

  @ellevar 22
  @sentinel 47_027
  # The patrol's middle, where reports 803 and 1250 were made.
  @lowlands {-3150.0, -730.0, -2640.0}
  @dominion 166

  setup do
    instance_id = 900 + rem(System.unique_integer([:positive]), 90_000)
    zone = {@ellevar, instance_id}

    {:ok, _} =
      InstanceSupervisor.start_instance(@ellevar, instance_id, %{id: @ellevar, name: "Ellevar"})

    on_exit(fn -> InstanceSupervisor.stop_instance(@ellevar, instance_id) end)
    {:ok, zone: zone}
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp sentinel(zone) do
    assert wait_until(fn -> find_sentinel(zone) != nil end, 120_000),
           "no Larallen Sentinel spawned"

    find_sentinel(zone)
  end

  defp find_sentinel(zone) do
    zone
    |> Instance.creatures_in_range(@lowlands, 400.0)
    |> Enum.find(&(&1.entity.creature_id == @sentinel))
    |> case do
      nil -> nil
      c -> c.entity.guid
    end
  catch
    # The zone is still loading its spawns: ask again.
    :exit, {:timeout, _} -> nil
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp ground({x, _y, z} = p) do
    case Terrain.height_at(@ellevar, x, z) do
      nil -> p
      h -> {x, h, z}
    end
  end

  # A point `d` m from `p` on the ground, toward the spline's middle.
  defp beside({x, _y, z}, d) do
    {cx, _, cz} = @lowlands
    len = max(:math.sqrt((cx - x) ** 2 + (cz - z) ** 2), 0.001)
    ground({x + (cx - x) / len * d, 0.0, z + (cz - z) / len * d})
  end

  defp sample(zone, guid) do
    c = creature(zone, guid)
    p = CreatureCombat.current_position(c, now())
    {gx, gy, gz} = ground(p)
    {_, y, _} = p

    %{
      state: c.ai.state,
      position: p,
      above_ground: Float.round(y - gy, 2),
      health: c.entity.health,
      at: {gx, gz}
    }
  end

  test "pulled from range on its patrol, the Sentinel fights on the ground, does not evade, and dies",
       %{zone: zone} do
    guid = sentinel(zone)
    # Let it set off along its patrol.
    Process.sleep(3_000)
    start = sample(zone, guid)
    assert start.state in [:patrol, :idle], "not patrolling: #{inspect(start)}"
    assert abs(start.above_ground) < 1.5, "patrolling off the ground: #{inspect(start)}"

    # A level 11 Engineer 20 m away hits it.
    spot = beside(start.position, 20.0)

    player =
      enter_player(zone, 11,
        class: 2,
        level: 11,
        position: spot,
        faction: @dominion,
        health: 10_000_000
      )

    {:ok, _, _} = Instance.damage_creature(zone, guid, player, 50)

    samples =
      for _ <- 1..60 do
        Process.sleep(200)
        sample(zone, guid)
      end

    trace = Enum.map_join(samples, "\n", &inspect/1)

    refute Enum.any?(samples, &(&1.state == :evade)), "it evaded:\n#{trace}"
    assert Enum.all?(samples, &(&1.state == :combat)), "it left the fight:\n#{trace}"
    assert Enum.all?(samples, &(abs(&1.above_ground) < 1.5)), "off the ground:\n#{trace}"
    last = List.last(samples)
    assert dist(last.position, spot) < 8.0, "it never closed in:\n#{trace}"
    assert player(zone, player).health < 10_000_000, "it never hit back:\n#{trace}"

    {:ok, :killed, _} =
      Instance.damage_creature(zone, guid, player, creature(zone, guid).entity.health)

    assert creature(zone, guid).ai.state == :dead
  end
end
