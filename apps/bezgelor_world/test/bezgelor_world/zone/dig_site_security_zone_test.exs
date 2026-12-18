defmodule BezgelorWorld.Zone.DigSiteSecurityZoneTest do
  @moduledoc """
  Dig Site Security (challenge 504) in the real Ellevar, as GitHub #2329 reports it: a level 14
  Exile Medic at Bio-Mech Facility 498 used the Dominion Bio-Mech Security lights (33146), they lit
  up, and the count stayed at 0. The challenge has no faction, so an Exile's use counts too.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Zone.Instance

  @challenge 504
  @light 33_146
  @facility 389
  # Outside the challenge's start place (WorldLocation2 27947, radius 120) and the report's position.
  @outside {-3100.0, -752.5, -2926.7}
  @reported {-3309.5, -752.5, -2926.7}

  defp run(zone, player),
    do: activity(zone, {:player_challenges, player}).challenges.active[@challenge]

  defp use_light(zone, player, light) do
    {x, y, z} = light.entity.position
    Instance.player_moved(zone, player, {x + 1.0, y, z}, nil)
    Instance.activate_unit(zone, player, light.entity.guid)
  end

  test "walking in starts it and each light counts once for an Exile" do
    zone = start_zone(world_id: 22, instance_id: 504_000 + System.unique_integer([:positive]))

    player =
      enter(zone, connection(),
        position: @outside,
        character: [level: 14, class: 4, faction_id: 167, world_zone_id: @facility],
        health: 100_000
      )

    # (The first check records where the player stands; the next one sees the walk in.)
    Process.sleep(1_500)
    assert run(zone, player) == nil
    Instance.player_moved(zone, player, @reported, nil)
    Instance.zone_entered(zone, player, @facility)
    assert eventually(fn -> match?(%{count: 0}, run(zone, player)) end, 5_000)

    lights = creatures_of(zone, @light, @reported, 250.0)
    assert length(lights) >= 8

    [first, second | _] = Enum.sort_by(lights, & &1.entity.guid)
    use_light(zone, player, first)
    assert eventually(fn -> match?(%{count: 1}, run(zone, player)) end, 5_000)

    use_light(zone, player, first)
    Process.sleep(1_500)
    assert %{count: 1} = run(zone, player)

    use_light(zone, player, second)
    assert eventually(fn -> match?(%{count: 2}, run(zone, player)) end, 5_000)
  end
end
