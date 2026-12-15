defmodule BezgelorWorld.Zone.ChallengeArrivalTest do
  @moduledoc """
  Player reports 686, 687 and 706: a challenge sat unlocked in the log and never started while the
  player stood where it takes place (Arachnicide and Egg Smasher in Venombite Pass on Crimson
  Isle, Pilfering Pearls in Seaspine Cove). Only Combat challenges flagged 0x20 started by
  themselves, on a kill. Now a challenge without flag 0x04 (all three) starts on its first counted
  kill or use, as the retail recordings show (Arachnicide came up at 2% and Pilfering Pearls at 1/6
  in FlamingGnats' playthrough, October 2018), and one with the flag starts when the player walks
  into its start location, else its indicator location (`Challenge.arrived/3`, run on the zone's
  activity tick). With `:challenge_event_starts` off, every challenge starts on walking in.

  The real Crimson Isle (world 870), as a level 3 Dominion player arrives: world entry in the
  island's zone unlocks both challenges, the player walks from the beach to Venombite Pass.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Challenge

  @arachnicide 252
  @egg_smasher 253
  @pilfering_pearls 328
  @flitterfly_chaser 410
  # Falkrin War Banners (Deradune): flag 0x04, its indicator 43992 (radius 200) is its start place.
  @war_banners 309
  @mollusk 26_462

  # Mondo's Beachhead (report 679), far from both challenges' places.
  @beach {-7990.8, -974.5, -246.6}
  # Where the reporter of 686 stood (Venombite Pass, WorldZone 1320).
  @venombite {-7259.7, -993.6, -488.6}

  test "walking into Venombite Pass starts neither Arachnicide nor Egg Smasher: they start on their first kill or smash" do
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

    Instance.player_moved(zone, player, @venombite, nil)
    Instance.zone_entered(zone, player, 1320)
    Process.sleep(2_500)
    assert active(zone, player) == []
  end

  test "a Venombite Spider killed in Crimson Isle starts Arachnicide, and the kill counts" do
    spider = hd(BezgelorData.Paths.target_group_creatures(Challenge.info(@arachnicide).target))
    groups = Challenge.creature_groups(spider)
    {s, _} = Challenge.unlock(%Challenge{}, @arachnicide, 0)

    {s, _out} = Challenge.event(s, {:kill, spider, groups}, 1_000, %{zones: [622]})
    assert s.active[@arachnicide].count == 1

    # Elsewhere (another zone) a kill starts nothing.
    {s2, _} = Challenge.unlock(%Challenge{}, @arachnicide, 0)
    {s2, _} = Challenge.event(s2, {:kill, spider, groups}, 1_000, %{zones: [483]})
    refute Challenge.active?(s2, @arachnicide)
  end

  test "with challenge_event_starts off, walking into Venombite Pass starts Arachnicide and Egg Smasher; staying there does not start them again" do
    Application.put_env(:bezgelor_world, :challenge_event_starts, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :challenge_event_starts) end)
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

  # Report 1311: a player who logs in inside a start place has not walked in, so the first check
  # after login starts nothing (Flitterfly Chaser then, Falkrin War Banners here: a challenge with
  # flag 0x04, which starts at its start place).
  test "a player who is already in a start place at the first check (login) does not start it" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @war_banners, 0)
    ctx = %{position: {-4508.5, -857.4, -1823.5}, zones: [583, 483]}

    {s, out} = Challenge.arrived(s, now, ctx)
    refute Challenge.active?(s, @war_banners)
    assert out == []

    # Walking out and back in is a walk in: it starts.
    {s, _} = Challenge.arrived(s, now, %{ctx | position: {-4108.5, -857.4, -1823.5}})
    {s, _} = Challenge.arrived(s, now, ctx)
    assert Challenge.active?(s, @war_banners)
  end

  # Flitterfly Chaser (410, no flag 0x04) starts on the first flitterfly caught, not on walking
  # into the grove (worldLocation 22406, radius 2514).
  test "walking into Everstar Grove does not start Flitterfly Chaser" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @flitterfly_chaser, 0)
    ctx = %{position: {-387.1, -1014.3, -3512.1}, zones: [1414]}

    {s, _} = Challenge.arrived(s, now, %{ctx | position: {-3213.9, -905.2, -536.8}})
    {s, _} = Challenge.arrived(s, now, ctx)
    refute Challenge.active?(s, @flitterfly_chaser)
  end

  test "Pilfering Pearls starts on the first mollusk used, not at its indicator, and not while on cooldown" do
    {s, _} = Challenge.unlock(%Challenge{}, @pilfering_pearls, 0)
    now = System.system_time(:millisecond)
    # The reporter of 706 stood here, in Seaspine Cove (WorldZone 1364, under 1305 and 1304).
    ctx = %{position: {-3508.0, -997.1, -5921.6}, zones: [1364, 1305, 1304]}

    # Walking in starts nothing.
    {s, _} = Challenge.arrived(s, now, %{ctx | position: @beach})
    {s, _} = Challenge.arrived(s, now, ctx)
    refute Challenge.active?(s, @pilfering_pearls)

    use =
      {:activate, @mollusk,
       BezgelorWorld.Quest.Relations.target_groups(@mollusk) ++
         Challenge.creature_groups(@mollusk)}

    # On cooldown (failed or completed a moment ago): a mollusk starts nothing.
    cooled = put_in(s.records[@pilfering_pearls].cooldown_until, now + 60_000)
    assert {%{active: active}, _} = Challenge.event(cooled, use, now, ctx)
    assert active == %{}

    # Off cooldown: the first mollusk starts it at 1/6.
    {s, out} = Challenge.event(s, use, now, ctx)
    assert s.active[@pilfering_pearls].count == 1

    assert Enum.any?(
             out,
             &match?({:send, %{result: :activate, challenge_id: @pilfering_pearls}}, &1)
           )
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

  # Skeech Slayer has no flag 0x04, so it starts on a walk in only with `:challenge_event_starts` off.
  defp walk_in_starts do
    Application.put_env(:bezgelor_world, :challenge_event_starts, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :challenge_event_starts) end)
  end

  test "a zone switch while the player stays inside the start circle is not a walk in (Skeech Slayer)" do
    walk_in_starts()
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
    walk_in_starts()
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
