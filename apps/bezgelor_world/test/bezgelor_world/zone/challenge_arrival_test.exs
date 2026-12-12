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
