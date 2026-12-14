defmodule BezgelorWorld.Zone.XasCannonZoneTest do
  @moduledoc """
  The XAS Retrofitted Cannon (Creature2 37346, Algoroc, Rockridge Hollow; GitHub #935) through the
  normal path: a player in Algoroc (world 51, its own spawns) presses the cannon
  (ClientActivateUnitCast), its activate spell 40526 starts, the Disable row 90878 holds the
  player for the countdown, the cannon stays, and the launch (ForcedMove 108600, 7000 ms) carries
  the player to the pond ahead (Creature2 37651, "xas warp pipe pond - q7618").
  """
  use BezgelorWorld.ScriptCase, async: false

  @cannon 37_346
  @pond 37_651
  @spell 40_526
  # (where the reports stand: report 2098's spot, 3 m from the cannon)
  @near {3711.7, -927.7, -3325.3}

  defp distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  test "pressing the cannon holds the player, keeps the cannon and lands the player at the pond" do
    zone = start_zone(world_id: 51)
    assert [cannon | _] = creatures_of(zone, @cannon, @near, 50.0)
    cannon_pos = cannon.entity.position
    assert distance(cannon_pos, @near) < 10.0

    guid =
      enter(zone, connection(),
        position: cannon_pos |> then(fn {x, y, z} -> {x + 2.0, y, z} end),
        character: [level: 16]
      )

    collect_packets(300)

    Instance.activate_unit(zone, guid, cannon.entity.guid, :cast, 7)
    # (the presser's own client gets ServerSpellConfirmCast for the cast it predicted)
    await_packet(:server_spell_confirm_cast)

    # The countdown: the player is held (the Disable aura of the cannon's spell).
    assert eventually(
             fn ->
               state = Instance.spell_state(zone, guid) || %{}
               Enum.any?(state[:auras] || [], &(&1.spell4_id == @spell and &1[:cc_state] == 12))
             end,
             # (the 3 s cast, then the row's 100 ms delay)
             6_000
           ),
           "the player is not held in the cannon"

    # The launch is at 7000 ms and the flight lasts 4000 ms.
    {:ok, start} = Instance.player_position(zone, guid) |> wrap()

    landed =
      eventually(
        fn ->
          {:ok, pos} = Instance.player_position(zone, guid) |> wrap()
          if distance(pos, start) > 100.0, do: pos
        end,
        14_000
      )

    assert landed, "the player was not launched"

    # Landed at the pond ahead of the cannon.
    {:ok, %{creature_spawns: spawns}} = BezgelorData.Store.get_creature_spawns(51)

    pond =
      spawns
      |> Enum.filter(&(&1.creature_id == @pond))
      |> Enum.map(fn %{position: [x, y, z]} -> {x, y, z} end)
      |> Enum.min_by(&distance(&1, cannon_pos))

    assert distance(landed, pond) < 10.0,
           "landed at #{inspect(landed)}, the pond is at #{inspect(pond)}"

    # The cannon is still there for the next player.
    assert [%{entity: %{guid: g}} | _] = creatures_of(zone, @cannon, cannon_pos, 5.0)
    assert g == cannon.entity.guid
  end

  defp wrap({:ok, pos}), do: {:ok, pos}
  defp wrap({_, _, _} = pos), do: {:ok, pos}
  defp wrap(other), do: flunk("no player position: #{inspect(other)}")
end
