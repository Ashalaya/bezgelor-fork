defmodule BezgelorWorld.CinematicTest do
  @moduledoc """
  The NexusForever cinematics, ported: packet order as NF `CinematicBase.StartPlayback`,
  ids in the cinematic range, faction and race choices, and (with the client
  oracle) every packet of every cinematic accepted by the client's parser.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World

  alias BezgelorWorld.Cinematic

  alias BezgelorWorld.Cinematic.{
    CrimsonIsleOnCreate,
    ElderootAwakens,
    ElderootBurns,
    EverstarGroveOnCreate,
    LevianBayOnCreate,
    NorthernWildsOnCreate,
    NoviceTutorialCombatProjector,
    NoviceTutorialOnEnter
  }

  @cinematics [
    NorthernWildsOnCreate,
    EverstarGroveOnCreate,
    CrimsonIsleOnCreate,
    LevianBayOnCreate,
    NoviceTutorialOnEnter,
    NoviceTutorialCombatProjector,
    ElderootAwakens,
    ElderootBurns
  ]
  @exile %{guid: 0x2000_0042, position: {4100.0, -660.0, -5140.0}, faction: 167, race: 1}
  @dominion %{guid: 0x2000_0043, position: {40.0, -852.0, -530.0}, faction: 166, race: 4}

  defp packets(module, viewer), do: Cinematic.packets(module.build(viewer), viewer)

  test "every cinematic starts with ServerCinematicNotify and ends with the closing notify and Complete" do
    for module <- @cinematics do
      cinematic = module.build(@exile)
      packets = Cinematic.packets(cinematic, @exile)

      assert [%World.ServerCinematicNotify{flags: 7, cancel_mode: 2} = start | _] = packets
      assert start.delay == cinematic.duration
      assert start.cinematic_id == cinematic.cinematic_id

      assert [
               %World.ServerCinematicNotify{flags: 0, cancel_mode: 0, cinematic_id: 0} = close,
               %World.ServerCinematicComplete{}
             ] =
               Enum.take(packets, -2)

      assert close.delay == cinematic.duration
    end
  end

  test "Northern Wilds: NF's order (start transition, actors, player view, texts, camera, scale, keyframes)" do
    packets = packets(NorthernWildsOnCreate, @exile)
    kinds = Enum.map(packets, & &1.__struct__)

    assert kinds == [
             World.ServerCinematicNotify,
             World.ServerCinematicCamera,
             World.ServerCinematicActorAdd,
             World.ServerCinematicActorAngle,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicActorAdd,
             World.ServerCinematicActorAngle,
             World.ServerCinematicStart,
             World.ServerCinematicActorVisibility,
             World.ServerCinematicText,
             World.ServerCinematicText,
             World.ServerCinematicText,
             World.ServerCinematicText,
             World.ServerCinematicCameraSpline,
             World.ServerCinematicCameraTransition,
             World.ServerCinematicScaleTransition,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicNotify,
             World.ServerCinematicComplete
           ]

    [_, _, %World.ServerCinematicActorAdd{unit_id: pod_actor, creature2_id: 13_562} | _] = packets
    assert pod_actor >= 0x4000_0000

    # The actor's visual effects play on it; the keyframes on the player.
    effects =
      for %World.ServerCinematicVisualEffectAdd{} = e <- packets,
          do: {e.visual_effect_id, e.unit_id}

    assert {7913, pod_actor} in effects
    assert {8345, @exile.guid} in effects

    assert [%{localized_text_id: 578_135, delay: 2900}, %{localized_text_id: 0, delay: 5700} | _] =
             for(%World.ServerCinematicText{} = t <- packets, do: t)
  end

  test "Northern Wilds: the drop pod the player can see gets its visual effect" do
    viewer = Map.put(@exile, :visible_creature, fn 13_649 -> 0x1000_0777 end)

    effects =
      for %World.ServerCinematicVisualEffectAdd{} = e <- packets(NorthernWildsOnCreate, viewer),
          do: {e.visual_effect_id, e.unit_id}

    assert {7913, 0x1000_0777} in effects
  end

  test "Everstar Grove: the player rides the ship (platform, 022B, transition position)" do
    packets = packets(EverstarGroveOnCreate, @exile)

    [%World.ServerCinematicActorAdd{unit_id: ship}] =
      for %World.ServerCinematicActorAdd{creature2_id: 48_242} = a <- packets, do: a

    [%World.ServerCinematicActorAdd{unit_id: player_actor}] =
      for %World.ServerCinematicActorAdd{creature2_id: 0} = a <- packets, do: a

    assert %World.ServerCinematicPlatformAdd{
             actor_unit_id: ^player_actor,
             platform_unit_id: ^ship,
             attachment_id: 23
           } =
             Enum.find(packets, &match?(%World.ServerCinematicPlatformAdd{}, &1))

    assert %World.ServerCinematicTransitionPosition{position: {4100.0, -660.0, -5140.0}} =
             Enum.find(packets, &match?(%World.ServerCinematicTransitionPosition{}, &1))

    assert Enum.any?(packets, &match?(%World.ServerCinematic022B{}, &1))
    # The second camera's spline starts at 4133 ms (see the moduledoc).
    assert %World.ServerCinematicCameraSpline{spline_id: 10_823, delay: 4133, spline_mode: 0} =
             Enum.find(
               packets,
               &match?(%World.ServerCinematicCameraSpline{spline_id: 10_823}, &1)
             )
  end

  test "Novice tutorial: Dorian for Exiles, Artemis for the Dominion; seat by race; holo flicker" do
    exile = packets(NoviceTutorialOnEnter, @exile)
    dominion = packets(NoviceTutorialOnEnter, @dominion)

    creatures = fn ps -> for %World.ServerCinematicActorAdd{creature2_id: id} <- ps, do: id end
    assert 73_427 in creatures.(exile) and 73_446 in creatures.(exile)
    assert 73_484 in creatures.(dominion) and 73_584 in creatures.(dominion)

    assert %{attachment_id: 69} =
             Enum.find(exile, &match?(%World.ServerCinematicPlatformAdd{}, &1))

    assert %{attachment_id: 24} =
             Enum.find(dominion, &match?(%World.ServerCinematicPlatformAdd{}, &1))

    assert length(
             for %World.ServerCinematicActorVisibility{hide: _, unit_id: u} <- exile,
                 u != 0,
                 do: u
           ) == 5

    assert Enum.any?(
             exile,
             &match?(%World.ServerCinematicFlags{delay: 32_500, flags: 262_143}, &1)
           )

    assert Enum.any?(exile, &match?(%World.ServerCinematicVisualEffectEnd{delay: 16_100}, &1))
  end

  test "Combat projector: 10 s, the player on the camera actor at the simulation start, a white-out" do
    packets = packets(NoviceTutorialCombatProjector, @exile)
    assert [%World.ServerCinematicNotify{delay: 10_000} | _] = packets
    assert Enum.count(packets, &match?(%World.ServerCinematicActorAdd{}, &1)) == 24
    assert Enum.any?(packets, &match?(%World.ServerCinematicPlatformAdd{attachment_id: 71}, &1))
    assert Enum.any?(packets, &match?(%World.ServerCinematicCamera{delay: 8500, flags: 0}, &1))
    assert Enum.any?(packets, &match?(%World.ServerCinematicScaleTransition{type: 2}, &1))
  end

  test "ids are unique across cinematics" do
    ids =
      for module <- @cinematics,
          p <- packets(module, @exile),
          id <-
            (case p do
               %World.ServerCinematicActorAdd{unit_id: id} -> [id]
               %World.ServerCinematicVisualEffectAdd{visual_effect_unique_id: id} -> [id]
               _ -> []
             end),
          do: id

    assert Enum.all?(ids, &(&1 >= 0x4000_0000))

    assert length(ids) == length(Enum.uniq(ids))
  end

  @tag :client_oracle
  @tag timeout: 600_000
  test "every packet of every cinematic is accepted by the client" do
    for module <- @cinematics, viewer <- [@exile, @dominion], packet <- packets(module, viewer) do
      payload = ClientOracle.encode(packet.__struct__, packet)

      assert :ok == ClientOracle.accepts?(packet.__struct__.opcode(), payload),
             "#{inspect(module)}: #{inspect(packet)}"
    end
  end
end
