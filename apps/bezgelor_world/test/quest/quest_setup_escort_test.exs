defmodule BezgelorWorld.Quest.QuestSetupEscortTest do
  @moduledoc """
  The tester replication of the escorts and tours (bez-yvb, 2026-10-22), step by step as a tester takes it:
  `/c quest setup <quest> reset add go` (`BezgelorWorld.QuestSetup`: the reset and the add against the
  live zone, then the travel step's own `BezgelorWorld.TeleportShortcuts.to_quest/2`), then talking to
  the unit or boarding the vehicle.

    * "Deciphering the Unknown" (6878), Zala Edgemaker (Dominion, level 13): "Calidor's not moving,
      before or after acceptance". The setup's `go` took her to the nearest spawn of Calidor Antevian,
      the one designed for the hand-in of 6880, 260 m from where his escort starts (his captured
      spawn), so the escort, which starts within `Escorts.start_range/0` of there, never did.
    * Aexa's Illium tour (9902): "nothing happens". "Hop on Aexa's Tour Hot Rod" (18912) has the tour's
      sights as its TargetGroup, not the Hot Rod, so boarding counted nothing and the ride after it
      could not count either; and the nine sight holograms stood in a ring round the Hot Rod (bug
      report 63: "7 or 8 holographic characters all with red exclamations").
    * Jakke's Thayd tour (9898), the same path on the Exile side.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, TaxiFlight}
  alias BezgelorWorld.{Escorts, QuestSetup, TeleportShortcuts}
  alias BezgelorWorld.Quest.MemoryStore

  # Where Zala Edgemaker logged in before the setup (dev log, 22:11:52).
  @zala_at {-5635.386, -982.168, -866.318}

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for {key, value} <- [escort_speed: 400.0, escort_park_ms: 100, escort_wait_range: 10_000.0] do
      Application.put_env(:bezgelor_world, key, value)
      on_exit(fn -> Application.delete_env(:bezgelor_world, key) end)
    end

    {:ok, id: id}
  end

  describe "Deciphering the Unknown (6878): quest setup, talk to Calidor, the escort walks" do
    @quest 6878
    @calidor 32_509

    test "go lands at the Calidor his escort starts from; he walks, and the escort is done when he arrives",
         %{id: id} do
      {:ok, route} = Escorts.route(12_598)
      zone = zone(22, escorts: true)
      world = for c <- creatures_of(zone, @calidor, hd(route.points), 1_000.0), do: c.entity.guid
      # His captured spawn, the designed receivers of 6880 and 6881, and 6878's own hand-in inside the
      # Recombination Complex (reports 1014, 1235); `go` still lands at the one his escort starts from.
      assert length(world) == 4

      guid =
        enter(zone, connection(),
          id: id,
          position: @zala_at,
          character: [level: 13, faction_id: 166, race: 3]
        )

      location = setup_and_go(zone, guid, id, ~w(#{@quest} reset add go))

      # Within the escort's start range: before, 260 m away at the hand-in of 6880.
      assert flat(location.position, hd(route.points)) <= Escorts.start_range(),
             "landed #{round(flat(location.position, hd(route.points)))} m from the escort's start"

      # The player talks to the Calidor in front of them; his copy walks off along the route.
      [calidor | _] =
        Enum.sort_by(
          creatures_of(zone, @calidor, location.position, 10.0),
          &flat(&1.entity.position, location.position)
        )

      Instance.entity_interact(zone, guid, calidor.entity.guid)
      assert eventually(fn -> copies(zone, world) != [] end, 3_000), "no copy of Calidor walks"
      [copy] = copies(zone, world)
      follow(zone, guid, copy, route)

      assert eventually(fn -> hd(objectives(id, @quest)) == 1 end, 5_000),
             "the escort is done: #{inspect(objectives(id, @quest))}"
    end
  end

  describe "the tours: quest setup, board the vehicle, the tour is done when it sets the rider down" do
    test "Aexa's Illium tour (9902): Aexa's Tour Hot Rod", %{id: id} do
      tour(id, 9902, 22, 69_791, 69_820..69_828, @zala_at, faction_id: 166, race: 3)
    end

    test "Jakke's Thayd tour (9898): Jakke's Tour Grinder", %{id: id} do
      tour(id, 9898, 51, 69_653, 69_710..69_719, {1600.0, -958.0, -2000.0},
        faction_id: 167,
        race: 1
      )
    end
  end

  defp tour(id, quest, world_id, vehicle, sights, from, character) do
    zone = zone(world_id)
    guid = enter(zone, connection(), id: id, position: from, character: [level: 14] ++ character)
    location = setup_and_go(zone, guid, id, ~w(#{quest} reset add go))
    assert objectives(id, quest) == [0, 0]

    # The vehicle stands beside the giver, and nothing stands on it: the sights are seen from the ride.
    assert [%{entity: %{guid: unit, position: at}}] =
             creatures_of(zone, vehicle, location.position, 30.0)

    assert flat(at, location.position) < 15.0

    for sight <- sights,
        do:
          assert(
            creatures_of(zone, sight, at, 30.0) == [],
            "sight #{sight} stands at the vehicle"
          )

    # Boarding it (ClientVehicleBoard) flies its route and counts the hop on.
    Instance.player_moved(zone, guid, at, nil)
    Instance.board_vehicle(zone, guid, unit, 3, 0)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 1_000

    assert eventually(fn -> objectives(id, quest) == [1, 0] end, 1_000),
           inspect(objectives(id, quest))

    # Set down at the end of the tour: done.
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    state = Enum.reduce_while(1..20, state, fn _, state -> fly_on(state) end)
    refute Map.has_key?(state.session_data, :taxi_flight)

    assert eventually(fn -> objectives(id, quest) == [1, 1] end, 2_000),
           inspect(objectives(id, quest))
  end

  # -- the setup -------------------------------------------------------------------------------

  # `/c quest setup <words>`: the quest steps against the zone, then the travel step's place, where the
  # player is put (the teleport itself is the connection's: `BezgelorWorld.GmActions.teleport/2`).
  defp setup_and_go(zone, guid, id, words) do
    {:ok, query, plan} = QuestSetup.parse(words)
    plan = %{plan | quest_id: String.to_integer(query)}
    assert plan.travel == :giver

    session = session(zone, guid, id)
    {results, [], _state} = QuestSetup.run(%{plan | travel: :none}, %{session_data: session})
    assert Enum.all?(results, &(&1.status == :done)), inspect(results)

    assert {:go, location, _text, _session} = TeleportShortcuts.to_quest(plan.quest_id, session)
    assert location.world_id == elem(zone, 0)
    Instance.player_moved(zone, guid, location.position, nil)
    location
  end

  defp session({world_id, instance_id} = zone, guid, id) do
    {:ok, entity} = Instance.get_entity(zone, guid)

    %{
      world_id: world_id,
      instance_id: instance_id,
      entity_guid: guid,
      character_id: id,
      entity: entity
    }
  end

  defp zone(world_id, opts \\ []) do
    scripts =
      if opts[:escorts],
        do: [
          {:map, [world_id], BezgelorWorld.Scripts.Escorts,
           %{world_id: world_id, slug: {:escorts, world_id}}}
        ],
        else: []

    start_zone(
      world_id: world_id,
      instance_id: 840_000 + System.unique_integer([:positive]),
      scripts: scripts
    )
  end

  # -- helpers ---------------------------------------------------------------------------------

  defp objectives(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{})[:objectives]

  defp copies(zone, world) do
    {:ok, route} = Escorts.route(12_598)

    for c <- creatures_of(zone, @calidor, hd(route.points), 1_000.0),
        c.entity.guid not in world,
        do: c.entity.guid
  end

  defp position(zone, guid) do
    case Instance.get_creature(zone, guid) do
      %{entity: %{position: p}} -> {:ok, p}
      _ -> :error
    end
  end

  # Keep the player beside the copy until it reaches the route's end.
  defp follow(zone, guid, copy, route, tries \\ 100) do
    last = List.last(route.points)

    case position(zone, copy) do
      {:ok, p} ->
        Instance.player_moved(zone, guid, p, nil)

        if flat(p, last) > 1.0 and tries > 0 do
          Process.sleep(100)
          follow(zone, guid, copy, route, tries - 1)
        else
          Instance.player_moved(zone, guid, last, nil)
        end

      :error ->
        :ok
    end
  end

  # The rider's connection, as BezgelorProtocol.TaxiFlight sees it (the test process runs it).
  defp connection_state({world_id, instance_id} = zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)

    %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{
        world_id: world_id,
        instance_id: instance_id,
        entity_guid: guid,
        entity: entity
      }
    }
  end

  defp fly_on(state) do
    if Map.has_key?(state.session_data, :taxi_flight) do
      %{ref: ref} = state.session_data.taxi_flight
      {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
      {:cont, state}
    else
      {:halt, state}
    end
  end

  defp flat({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))
end
