defmodule BezgelorWorld.Zone.ThaydSprintTest do
  @moduledoc """
  Player report 291: Super Sprinter Annalia (Creature2 52736) at Spaceport Horizon in Thayd "cannot
  be spoken to". Her Creature2 row ("Super Sprinter Annalia - Ch1002 Start - Thayd - KLW") gives the
  client nothing to offer on a click: no activate spell, no activation prompt, no gossip set, no
  quests, no vendor or trainer role. The client does not send anything when such a unit is clicked.
  Her neighbour Benai (52789, "Ch1003 Start", same designer and flags) has the generic activate
  spell 1817; she has none.

  She marks the start of challenge 1002 "Thayd Sprint" (General, target 0, area WorldZone 122
  Thayd): its start location, WorldLocation2 41553, is her spawn point, and the race ends at its
  indicator, 41555 in Fortune's Ground. The challenge starts when the player walks into her spot,
  or from the challenge log while standing there.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Quest.ObjectiveRules
  alias BezgelorWorld.Zone.InstanceSupervisor

  @annalia 52_736
  @thayd_sprint 1002
  @thayd 51
  @spaceport_horizon 2548

  # Where the reporter of 291 stood, 3 m from her.
  @reporter {4008.2, -788.1, -2390.4}
  # Spaceport Horizon, 60 m north of her.
  @away {4010.7, -787.9, -2331.7}

  setup_all do
    instance = 51_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(@thayd, instance, %{id: @thayd, scripts: []})
    on_exit(fn -> InstanceSupervisor.stop_instance(@thayd, instance) end)
    # The whole Thayd instance indexes its spawns (and the script registry) once.
    _ = :sys.get_state(pid, 60_000)
    {:ok, zone: {@thayd, instance}}
  end

  test "the client tables give Annalia nothing to talk about: she marks where Thayd Sprint starts" do
    # For an Exile, as the reporter was (a Dominion player can attack her, faction 171).
    assert ObjectiveRules.offers_nothing?(@annalia, [167])
    assert {:ok, annalia} = BezgelorData.Store.get_creature_full(@annalia)
    assert annalia.gossipSetId == 0
    assert annalia.spell4IdActivate00 == 0

    info = Challenge.info(@thayd_sprint)
    assert info.type == 2
    # Its area is Thayd (WorldZone 122), the parent of Spaceport Horizon.
    assert info.restriction_zone == 122
    assert info.start_location == 41_553
    assert {:ok, start} = BezgelorData.get_world_location(41_553)

    assert {start.position0, start.position1, start.position2} ==
             {4010.683105, -787.947266, -2391.753906}
  end

  test "walking up to Annalia starts Thayd Sprint", %{zone: zone} do
    id = 91_000 + System.unique_integer([:positive])

    player =
      enter(zone, connection(),
        id: id,
        position: @away,
        character: [level: 15, faction_id: 167, world_zone_id: @spaceport_horizon],
        health: 100_000
      )

    assert eventually(fn -> unlocked?(zone, player, @thayd_sprint) end, 5_000)

    # A tick away from her starts nothing.
    Process.sleep(1_200)
    refute @thayd_sprint in active(zone, player)

    Instance.player_moved(zone, player, @reporter, nil)
    assert eventually(fn -> @thayd_sprint in active(zone, player) end, 3_000)
  end

  test "a player who arrives beside her starts Thayd Sprint from the challenge log", %{zone: zone} do
    id = 92_000 + System.unique_integer([:positive])

    player =
      enter(zone, connection(),
        id: id,
        position: @reporter,
        character: [level: 15, faction_id: 167, world_zone_id: @spaceport_horizon],
        health: 100_000
      )

    assert eventually(fn -> unlocked?(zone, player, @thayd_sprint) end, 5_000)

    # Arriving inside her circle (a teleport to her) is not a walk in.
    Process.sleep(1_200)
    refute @thayd_sprint in active(zone, player)

    Instance.activity(
      zone,
      player,
      {:challenge, %{challenge_id: @thayd_sprint, choice: :activate, data: 0}}
    )

    assert eventually(fn -> @thayd_sprint in active(zone, player) end, 3_000)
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
      _ -> []
    end
  end
end
