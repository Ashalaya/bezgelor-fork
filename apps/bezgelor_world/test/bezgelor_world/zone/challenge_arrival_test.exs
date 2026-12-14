defmodule BezgelorWorld.Zone.ChallengeArrivalTest do
  @moduledoc """
  Player reports 686, 687 and 706: a challenge sat unlocked in the log and never started while the
  player stood where it takes place (Arachnicide and Egg Smasher in Venombite Pass on Crimson
  Isle, Pilfering Pearls in Seaspine Cove). Only Combat challenges flagged 0x20 started by
  themselves, on a kill. Now an unlocked challenge starts when the player walks into its start
  location, else its indicator location (`Challenge.arrived/3`, run on the zone's activity tick).

  The real Crimson Isle (world 870), as a level 3 Dominion player arrives: world entry in the
  island's zone unlocks both challenges, the player walks from the beach to Venombite Pass.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Challenge

  @arachnicide 252
  @egg_smasher 253
  @pilfering_pearls 328
  @flitterfly_chaser 410

  # Mondo's Beachhead (report 679), far from both challenges' places.
  @beach {-7990.8, -974.5, -246.6}
  # Where the reporter of 686 stood (Venombite Pass, WorldZone 1320).
  @venombite {-7259.7, -993.6, -488.6}

  test "walking into Venombite Pass starts Arachnicide and Egg Smasher; staying there does not start them again" do
    zone = start_zone(world_id: 870, instance_id: 870_000 + System.unique_integer([:positive]))

    player =
      enter(zone, connection(),
        position: @beach,
        character: [level: 3, faction_id: 166, world_zone_id: 1236],
        health: 100_000
      )

    assert eventually(
             fn ->
               unlocked?(zone, player, @arachnicide) and unlocked?(zone, player, @egg_smasher)
             end,
             3_000
           )

    # A tick on the beach starts nothing.
    Process.sleep(1_200)
    assert active(zone, player) == []

    Instance.player_moved(zone, player, @venombite, nil)
    Instance.zone_entered(zone, player, 1320)

    assert eventually(fn -> active(zone, player) == [@arachnicide, @egg_smasher] end, 3_000)

    # Abandoned while standing there: it is not started again until the player comes back in.
    activity(zone, {:challenge, player, :abandon, @arachnicide, 1})
    Process.sleep(1_200)
    assert active(zone, player) == [@egg_smasher]
  end

  # Report 1311: Flitterfly Chaser (410) is unlocked in Everstar Grove and its start place
  # (worldLocation 22406, radius 2514) covers the whole grove. A player who logs in inside it
  # has not walked in, so the first check after login starts nothing.
  test "a player who is already in a start place at the first check (login) does not start it" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @flitterfly_chaser, 0)
    # Report 1753's position, in Everstar Grove.
    ctx = %{position: {-387.1, -1014.3, -3512.1}, zones: [1414]}

    {s, out} = Challenge.arrived(s, now, ctx)
    refute Challenge.active?(s, @flitterfly_chaser)
    assert out == []

    # Walking out and back in is a walk in: it starts.
    {s, _} = Challenge.arrived(s, now, %{ctx | position: {-3213.9, -905.2, -536.8}})
    {s, _} = Challenge.arrived(s, now, ctx)
    assert Challenge.active?(s, @flitterfly_chaser)
  end

  test "Pilfering Pearls starts at its indicator (no start location), and not again while on cooldown" do
    {s, _} = Challenge.unlock(%Challenge{}, @pilfering_pearls, 0)
    now = System.system_time(:millisecond)
    # The reporter of 706 stood here, in Seaspine Cove (WorldZone 1364, under 1305 and 1304).
    ctx = %{position: {-3508.0, -997.1, -5921.6}, zones: [1364, 1305, 1304]}

    # Walking in: the first check is outside (the beach), the next one is at the place.
    {s, _} = Challenge.arrived(s, now, %{ctx | position: @beach})
    {s, out} = Challenge.arrived(s, now, ctx)
    assert Challenge.active?(s, @pilfering_pearls)

    assert Enum.any?(
             out,
             &match?({:send, %{result: :activate, challenge_id: @pilfering_pearls}}, &1)
           )

    # On cooldown (failed or completed a moment ago): walking back in starts nothing.
    s = %{s | active: %{}, inside: MapSet.new()}
    s = put_in(s.records[@pilfering_pearls].cooldown_until, now + 60_000)
    assert {%{active: active}, []} = Challenge.arrived(s, now, ctx)
    assert active == %{}
  end

  # Report 2533: Skeech Slayer (336, Combat, flags 0, area WorldZone 1346 Engineering Sublevel Theta, indicator
  # WorldLocation2 43705 of radius 76). The terrain map gives Olyssia (3030) over the whole station, and near
  # the deck at marker 20019 (a marker of 3030, where two of the skeech stand) the server's zone switches to
  # 3030 and back to 1346 while the player stays inside the circle. Each switch back counted as a walk in:
  # the challenge started, failed 10 s after the next switch out, and started again.
  @skeech_slayer 336
  @levian_bay 1387
  @sublevel [1346, 1306, 1304]
  @olyssia [3030]
  # Inside the circle: between marker 20018 and the deck, and at the deck (33 and 40 m from its centre).
  @station {-1868.7, -964.6, -6243.5}
  @deck {-1839.3, -956.8, -6235.2}
  # Outside the circle (147 m from its centre).
  @outside {-1868.2, -978.0, -6400.0}

  defp skeech(position, zones), do: %{position: position, zones: zones, world_id: @levian_bay}

  test "a zone switch while the player stays inside the start circle is not a walk in (Skeech Slayer)" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @skeech_slayer, 0)

    {s, _} = Challenge.arrived(s, now, skeech(@outside, @sublevel))

    # Walked into the circle at the deck, where the server's zone is 3030: outside the area, no start.
    {s, _} = Challenge.arrived(s, now + 1_000, skeech(@deck, @olyssia))
    {s, _} = Challenge.arrived(s, now + 2_000, skeech(@deck, @olyssia))
    refute Challenge.active?(s, @skeech_slayer)

    # Into the station: the zone switches to 1346, the player has not walked in again.
    {s, out} = Challenge.arrived(s, now + 3_000, skeech(@station, @sublevel))
    refute Challenge.active?(s, @skeech_slayer)
    assert out == []

    # Back and forth over the deck: still nothing.
    {s, _} = Challenge.arrived(s, now + 4_000, skeech(@deck, @olyssia))
    {s, _} = Challenge.arrived(s, now + 5_000, skeech(@station, @sublevel))
    refute Challenge.active?(s, @skeech_slayer)

    # Out of the circle and back in, inside the area: a walk in, it starts.
    {s, _} = Challenge.arrived(s, now + 6_000, skeech(@outside, @sublevel))
    {s, _} = Challenge.arrived(s, now + 7_000, skeech(@station, @sublevel))
    assert Challenge.active?(s, @skeech_slayer)
  end

  test "a walk in whose zone change comes one check after the move still starts it" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @skeech_slayer, 0)

    {s, _} = Challenge.arrived(s, now, skeech(@outside, @olyssia))
    # The move is seen before the zone change that comes with it.
    {s, _} = Challenge.arrived(s, now + 1_000, skeech(@station, @olyssia))
    refute Challenge.active?(s, @skeech_slayer)
    {s, _} = Challenge.arrived(s, now + 2_000, skeech(@station, @sublevel))
    assert Challenge.active?(s, @skeech_slayer)
  end

  defp unlocked?(zone, player, id) do
    case activity(zone, {:player_challenges, player}) do
      %{challenges: %{records: records}} -> match?(%{unlocked: true}, records[id])
      _ -> false
    end
  end

  defp active(zone, player) do
    case activity(zone, {:player_challenges, player}) do
      %{challenges: %{active: a}} -> a |> Map.keys() |> Enum.sort()
      _ -> :none
    end
  end
end
