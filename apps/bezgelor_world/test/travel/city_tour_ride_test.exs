defmodule BezgelorWorld.Travel.CityTourRideTest do
  @moduledoc """
  Report 776 (issue 1144), "Illium Tour: Travel and Trade" (9902): the tour bike drove off without the
  character, the camera went with it while the character could still be moved, and no text explained
  the stops. The same rides serve the three tours of Thayd (9898-9900) and the other two of Illium
  (9903, 9904).

  A mounted player who boards is the first half: the client drops the mount, takes control of its own
  unit again and ignores the platform command onto the bike (`BezgelorWorld.Zone.Mounts.dismount/2`,
  `control_back: false`).

  The text is the second: the client's LocalizedText holds the guides' lines for every stop, and
  the tours' Spline2 nodes number the stops (`eventId`). `tools/vehicle_routes/generate.py` joins them
  (the route's `lines`); the vehicle says them to its rider on the way.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Spline
  alias BezgelorProtocol.{ClientOracle, Connection, PacketWriter, TaxiFlight}
  alias BezgelorProtocol.Packets.World.{ServerMovementControl, ServerStoryTextUnit}
  alias BezgelorWorld.Quest.MemoryStore

  # {quest, world, vehicle}
  @tours [
    {9898, 51, 69_653},
    {9899, 51, 69_654},
    {9900, 51, 69_655},
    {9902, 22, 69_791},
    {9903, 22, 69_795},
    {9904, 22, 69_796}
  ]
  # Equivar, a ground mount.
  @mount_spell 2823

  # The first tour of Illium: each line with what stands where it is said, and how near.
  @illium_1 [
    # "First on the tour is the taxi here in Spaceport Alpha." The Illium Taxi Kiosk.
    {653_250, {-3384.2, -651.2}},
    # "Next we have the shipping and transit operation": Captain Cryzin and the ships.
    {654_798, {-3603.0, -630.6}},
    # "On this platform we have the business sector", then the auctioneer and commodities broker.
    {654_806, {-3678.2, -863.4}},
    {654_808, {-3678.2, -863.4}},
    # "Up ahead is one of our many mailboxes."
    {654_811, {-3482.6, -776.5}},
    # "Beyond this door lies the Enigma Chamber", then its work.
    {654_813, {-3475.9, -1046.6}},
    {654_814, {-3475.9, -1046.6}},
    # "We are passing through the Parade Grounds."
    {654_817, {-3483.3, -1032.0}},
    # "Here is the transmat terminal", then its sync.
    {654_893, {-3427.8, -743.4}},
    {654_897, {-3427.8, -743.4}},
    # "the mount vendor in Spaceport Alpha", then what one may buy.
    {654_829, {-3410.9, -800.4}},
    {654_830, {-3410.9, -800.4}},
    # "Next on the tour is the Protostar Housing Initiative."
    {654_831, {-3249.2, -826.6}}
  ]

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  for {quest, world, vehicle} <- @tours do
    test "a mounted rider leaves with the vehicle: the tour of #{quest}", %{id: id} do
      {zone, guid, flight} =
        board(id, unquote(quest), unquote(world), unquote(vehicle), mounted: true)

      mount = player_info(zone, guid).mount.guid
      {packets, _state} = TaxiFlight.start(connection_state(zone, guid), flight)
      assert [{:server_movement_control_remove, _}] = packets
      sent = collect_packets(500)

      gone =
        Enum.find_index(
          sent,
          &match?({:server_entity_destroy, <<^mount::little-32, _::bits>>}, &1)
        )

      taken = Enum.find_index(sent, &match?({:server_movement_control_remove, _}, &1))
      seated = Enum.find_index(sent, &match?({:server_vehicle_passenger_add, _}, &1))

      assert is_integer(gone) and is_integer(taken) and is_integer(seated),
             inspect(Enum.map(sent, &elem(&1, 0)))

      assert gone < taken and taken < seated

      refute {:server_movement_control,
              encode(%ServerMovementControl{ticket: 1, immediate: true, unit_id: guid})} in sent

      assert %{mount: nil, taxi: %{passenger: ^guid, creature_id: unquote(vehicle)}} =
               player_info(zone, guid)
    end

    test "the vehicle explains its stops and the tour of #{quest} is done at its end", %{id: id} do
      {zone, guid, flight} = board(id, unquote(quest), unquote(world), unquote(vehicle))
      assert objectives(id, unquote(quest)) == [1, 0]

      {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
      %{vehicle: unit, legs: legs, splines: [spline]} = state.session_data.taxi_flight
      assert [%{lines: lines}] = Enum.filter(legs, &(&1.kind == :spline))

      # Every stop the route makes on the way has words, said once the vehicle stands there.
      said = Enum.map(lines, fn {ms, _text} -> Spline.position_at(spline, ms) end)

      for {point, arrive, depart} <- stops(spline) do
        assert Enum.any?(said, &(flat(&1, point) < 0.5)),
               "nothing is said at the stop at #{inspect(point)} (#{arrive}-#{depart} ms)"
      end

      texts = Enum.map(lines, &elem(&1, 1))
      assert texts == Enum.uniq(texts)
      assert lines == Enum.sort(lines)

      # The line goes to the rider, from the vehicle they sit in.
      {_, text} = hd(lines)
      %{ref: ref} = state.session_data.taxi_flight

      assert {[{opcode, payload}], state} =
               TaxiFlight.handle({:taxi_flight, ref, {:line, text}}, state)

      assert opcode == :server_story_text_unit
      assert payload == encode(%ServerStoryTextUnit{text_id: text, unit_id: unit})
      if ClientOracle.available?(), do: assert(ClientOracle.accepts?(opcode, payload) == :ok)

      state = Enum.reduce_while(1..20, state, fn _, state -> fly_on(state) end)
      refute Map.has_key?(state.session_data, :taxi_flight)

      assert eventually(fn -> objectives(id, unquote(quest)) == [1, 1] end, 2_000),
             inspect(objectives(id, unquote(quest)))
    end
  end

  test "the first tour of Illium says each line where its subject stands", %{id: id} do
    {_zone, _guid, flight} = board(id, 9902, 22, 69_791)
    %{splines: [spline], lines: lines} = flight
    assert Enum.map(lines, &elem(&1, 1)) == Enum.map(@illium_1, &elem(&1, 0))

    for {{ms, text}, {text, {x, z}}} <- Enum.zip(lines, @illium_1) do
      at = Spline.position_at(spline, ms)
      assert flat(at, {x, 0.0, z}) < 1.0, "#{text} is said at #{inspect(at)}"
    end
  end

  test "the lines come on their own as the vehicle goes, and stop with the ride", %{id: id} do
    {zone, guid, flight} = board(id, 9902, 22, 69_791)
    flight = %{flight | lines: [{20, 653_250}, {60, 654_798}, {60_000, 654_831}]}
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    %{ref: ref} = state.session_data.taxi_flight
    # Off the pad and up to the spline's start: nothing is said before the route begins.
    refute_receive {:taxi_flight, ^ref, {:line, _}}, 100
    state = to_spline(state)
    assert_receive {:taxi_flight, ^ref, {:line, 653_250}}, 1_000
    assert_receive {:taxi_flight, ^ref, {:line, 654_798}}, 1_000

    state = Enum.reduce_while(1..20, state, fn _, state -> fly_on(state) end)
    assert {[], ^state} = TaxiFlight.handle({:taxi_flight, ref, {:line, 654_831}}, state)
  end

  test "a ride with no guide has no lines", %{id: id} do
    # The Hot Rod to Hycrest (9905).
    MemoryStore.save_quest(id, %{id: 9905, state: 1, flags: 2, objectives: [0], reset: nil})
    {:ok, %{at: at}} = BezgelorData.Store.get_vehicle_route(69_943)
    zone = start_zone(world_id: 22, instance_id: 850_000 + System.unique_integer([:positive]))
    [hot_rod] = creatures_of(zone, 69_943, List.to_tuple(at), 5.0)
    %{unit_vehicle_id: vehicle_id} = BezgelorWorld.Zone.VehicleSeats.vehicle(69_943)

    assert %{lines: []} =
             BezgelorWorld.VehicleRoutes.flight(22, 69_943, vehicle_id, hot_rod.entity)
  end

  # -- helpers ---------------------------------------------------------------------------------

  # The player has the quest, stands at its vehicle (mounted or not) and boards it.
  defp board(id, quest, world, vehicle, opts \\ []) do
    MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})
    zone = start_zone(world_id: world, instance_id: 850_000 + System.unique_integer([:positive]))
    {:ok, %{at: at}} = BezgelorData.Store.get_vehicle_route(vehicle)
    {x, y, z} = at = List.to_tuple(at)
    [unit] = creatures_of(zone, vehicle, at, 5.0)

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 14, faction_id: if(world == 22, do: 166, else: 167)]
      )

    if opts[:mounted] do
      Instance.cast_spell(zone, guid, %{spell4_id: @mount_spell})
      assert eventually(fn -> player_info(zone, guid).mount != nil end, 5_000), "not mounted"
    end

    collect_packets(500)
    Instance.board_vehicle(zone, guid, unit.entity.guid, 3, 0)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 1_000
    collect_packets(200)
    {zone, guid, flight}
  end

  # The points the route stops at on the way (not its ends): {point, arrival, departure}.
  defp stops(spline) do
    [spline.points, spline.arrive, spline.depart]
    |> Enum.zip()
    |> Enum.drop(1)
    |> Enum.drop(-1)
    |> Enum.map(fn {point, arrive, depart} ->
      {point, round(arrive * spline.cycle_ms), round(depart * spline.cycle_ms)}
    end)
    |> Enum.filter(fn {_point, arrive, depart} -> depart - arrive > 4_000 end)
  end

  defp to_spline(%{session_data: %{taxi_flight: %{legs: [%{kind: :spline} | _]}}} = state),
    do: state

  defp to_spline(state) do
    {_packets, state} = leg_end(state)
    to_spline(state)
  end

  defp fly_on(state) do
    if Map.has_key?(state.session_data, :taxi_flight),
      do: {:cont, state |> leg_end() |> elem(1)},
      else: {:halt, state}
  end

  defp leg_end(state) do
    %{ref: ref} = state.session_data.taxi_flight
    TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
  end

  defp objectives(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{})[:objectives]

  defp player_info({world_id, instance_id}, guid),
    do: GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state).player_info[guid]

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

  defp flat({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
