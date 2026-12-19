defmodule BezgelorWorld.E2E.StarchaserTransportSessionTest do
  @moduledoc """
  "Expedition: The Starchaser" over the wire, there and back, for both factions: the transport ship in Farside (world
  1421; Creature2 46003 at the Exiles' Touchdown Site Bravo, 51705 at the Dominion's Sovereign's Landing, InstancePortal
  60, type 1: no game mode dialog) takes a character into Space Madness (world 2149), the arrival counts the quest's step
  (8794 for the Exiles, 8793 for the Dominion: EnterZone 2411, Space Station Venture), and the shuttle's way out
  (Creature2 46014, "Leave Space Station Venture") brings the character back to the transport. A character with no stored
  way back, and one who logged out aboard and comes back after the instance has closed, stand at their own faction's
  transport. The whole quest is played as well: taken from the faction's Captain Tero, handed in to the one aboard.

  The unit names level 29 (its `prerequisiteIdAnimState`), one below its portal, as the quest does.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.{GroupRun, Instances, Services, TestClient}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 600_000

  @farside 1421
  @space_madness 2149
  @way_out 46_014
  # Captain Tero aboard the shuttle, the receiver of both quests (WorldLocation2 37670)
  @tero_aboard 45_900

  # faction, the transport, the quest, its zone, the transport's place (the marker of the quest's step)
  @exile {167, 46_003, 8794, 1491, {4424.82, -708.33, -5587.08}}
  @dominion {166, 51_705, 8793, 1490, {3968.68, -721.66, -5125.59}}

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_starchaser_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_starchaser_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_starchaser_listener)}
  end

  setup do
    on_exit(fn ->
      for i <- Instances.list(), do: Instances.force_reset(i.key)
      InstanceSupervisor.stop_instance(@farside, 1)
    end)

    # Farside loads its spawns before it serves the first entry (longer than the entry's wait, cold).
    pid =
      case InstanceSupervisor.start_instance(@farside, 1, %{id: @farside, name: "Farside"}) do
        {:ok, pid} -> pid
        {:error, {:already_started, pid}} -> pid
      end

    :sys.get_state(pid, 120_000)
    :ok
  end

  # A character at `{x, y, z}` in its faction's zone of Farside, with an empty quest log.
  defp standing(name, level, {faction, _unit, _quest, zone, _place}, position) do
    p = GroupRun.player(name, 1, 1, level, faction, at: {@farside, zone, position})
    MemoryStore.reset(p.character.id)
    on_exit(fn -> MemoryStore.reset(p.character.id) end)
    p
  end

  # A character two metres from its faction's transport, holding the quest.
  defp beside(name, level, {_faction, _unit, quest, _zone, {x, y, z}} = route) do
    p = standing(name, level, route, {x + 2.0, y, z})

    :ok =
      MemoryStore.save_quest(p.character.id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: [0],
        reset: nil
      })

    p
  end

  defp progress(p, quest) do
    case Enum.find(MemoryStore.load(p.character.id), &(&1.id == quest)) do
      %{objectives: [n | _]} -> n
      _ -> nil
    end
  end

  defp eventually(fun) do
    Enum.find_value(1..100, fn _ ->
      case fun.() do
        result when result not in [nil, false] -> result
        _ -> Process.sleep(100) && nil
      end
    end)
  end

  # Press the unit of `creature_id` near `position` in `zone`, as the client does for an instance portal.
  defp click(client, zone, creature_id, position) do
    unit =
      eventually(fn ->
        zone
        |> Instance.creatures_in_range(position, 30.0, false)
        |> Enum.find(&(&1.entity.creature_id == creature_id))
      end)

    assert unit, "unit #{creature_id} is not standing in #{inspect(zone)}"

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(unit.entity.guid)
      |> PacketWriter.write_bits(Instances.interaction_type(), 7)
      |> PacketWriter.to_binary()

    {TestClient.send_packet(client, :client_entity_interact, payload), unit.entity.position}
  end

  # Through the transport and into the station: the client and the instance.
  defp aboard(client, {_faction, transport, _quest, _zone, place}) do
    {client, _} = click(client, {@farside, 1}, transport, place)
    {client, @space_madness} = GroupRun.change_world(client)
    client = GroupRun.loaded(client)
    [%{key: instance}] = Enum.filter(Instances.list(), &(&1.world_id == @space_madness))
    {client, instance}
  end

  # Press the way out, a few steps from the arrival, and load into Farside.
  defp leave(client, instance, p) do
    {x, y, z} = arrival = position(instance, p)
    client = Enum.reduce(1..5, client, fn i, c -> GroupRun.move(c, {x, y, z + i * 3.0}) end)
    {client, _} = click(client, instance, @way_out, arrival)
    {client, @farside} = GroupRun.change_world(client)
    GroupRun.loaded(client)
  end

  defp position(zone, p) do
    {:ok, entity} = Instance.get_entity(zone, EntityId.player(p.character.id))
    entity.position
  end

  defp distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  for {side, name, route} <- [
        {"Exile", "Starexile", :exile},
        {"Dominion", "Stardominion", :dominion}
      ] do
    test "#{side}: the transport leads to Space Station Venture, the quest's step counts, and the way out leads back",
         ctx do
      {_faction, transport, quest, _zone, place} = route = route(unquote(route))
      p = beside(unquote(name), 29, route)
      client = GroupRun.enter(ctx.port, p)
      assert progress(p, quest) == 0

      # There.
      {client, at} = click(client, {@farside, 1}, transport, place)
      assert distance(at, place) < 0.1
      {client, world} = GroupRun.change_world(client)
      assert world == @space_madness
      client = GroupRun.loaded(client)

      assert eventually(fn -> progress(p, quest) == 1 end),
             "quest #{quest}: #{inspect(progress(p, quest))}"

      # Back: the way out stands aboard the shuttle, a few steps from the arrival.
      [%{key: instance}] = Enum.filter(Instances.list(), &(&1.world_id == @space_madness))
      {x, y, z} = arrival = position(instance, p)
      client = Enum.reduce(1..5, client, fn i, c -> GroupRun.move(c, {x, y, z + i * 3.0}) end)
      {client, exit_at} = click(client, instance, @way_out, arrival)
      assert distance(exit_at, arrival) < 25.0
      {client, world} = GroupRun.change_world(client)
      assert world == @farside
      client = GroupRun.loaded(client)
      assert distance(position({@farside, 1}, p), place) < 5.0

      TestClient.close(client)
    end

    test "#{side}: a level 28 character is refused", ctx do
      {_faction, transport, _quest, _zone, place} = route = route(unquote(route))
      client = GroupRun.enter(ctx.port, beside(unquote(name) <> "low", 28, route))
      {client, _} = click(client, {@farside, 1}, transport, place)
      {client, <<code, _::binary>>} = TestClient.expect(client, :server_generic_error, 15_000)
      assert code == Instances.error_code(:wrong_level)
      refute Enum.any?(Instances.list(), &(&1.world_id == @space_madness))
      TestClient.close(client)
    end

    test "#{side}: the quest from Captain Tero in Farside to Captain Tero aboard", ctx do
      {_faction, transport, quest, _zone, place} = route = route(unquote(route))
      {giver, {x, y, z}} = captain(unquote(route))
      p = standing(unquote(name) <> "quest", 29, route, {x + 2.0, y, z})
      client = GroupRun.enter(ctx.port, p)

      # The captain stands where the test says, and gives the quest there.
      [unit] =
        {@farside, 1}
        |> Instance.creatures_in_range({x, y, z}, 1.0, false)
        |> Enum.filter(&(&1.entity.creature_id == giver))

      assert distance(unit.entity.position, {x, y, z}) < 0.1
      client = TestClient.send_packet(client, :client_quest_accept, Wire.quest_accept(quest))
      {client, state} = TestClient.expect(client, :server_quest_state_change)
      assert Wire.quest_state(state) == {quest, 1}

      # The transport is a short walk away.
      {tx, ty, tz} = place
      client = walk(client, {x + 2.0, y, z}, {tx + 2.0, ty, tz})
      assert distance(position({@farside, 1}, p), place) < 3.0
      {client, _} = click(client, {@farside, 1}, transport, place)
      {client, @space_madness} = GroupRun.change_world(client)

      {client, state} =
        TestClient.expect(GroupRun.loaded_keeping(client), :server_quest_state_change)

      assert Wire.quest_state(state) == {quest, 2}

      # Handed in to the captain aboard.
      [%{key: instance}] = Enum.filter(Instances.list(), &(&1.world_id == @space_madness))
      at = position(instance, p)
      near = Instance.creatures_in_range(instance, at, 40.0, false)
      assert Enum.any?(near, &(&1.entity.creature_id == @tero_aboard))
      client = TestClient.send_packet(client, :client_quest_complete, Wire.quest_complete(quest))
      {client, state} = TestClient.expect(client, :server_quest_state_change)
      assert Wire.quest_state(state) == {quest, 3}
      TestClient.close(client)
    end

    test "#{side}: with no stored way back the way out leads to the faction's own transport, over the wire",
         ctx do
      {_faction, _transport, _quest, _zone, place} = route = route(unquote(route))
      p = beside(unquote(name) <> "lost", 29, route)
      {client, instance} = aboard(GroupRun.enter(ctx.port, p), route)

      # Neither the connection nor the database knows where the character came from.
      :ok =
        Services.run(p.character.id, fn state ->
          {:ok, [], %{state | session_data: Map.delete(state.session_data, :instance_return)}}
        end)

      :ok = BezgelorDb.Instances.clear_return(p.character.id)

      client = leave(client, instance, p)
      assert distance(position({@farside, 1}, p), place) < 1.0
      TestClient.close(client)
    end

    for stored <- [true, false] do
      kept = if stored, do: "a stored way back", else: "no stored way back"

      test "#{side}: logged out aboard with #{kept}, back after the instance has closed", ctx do
        {_faction, _transport, quest, _zone, {x, y, z} = place} = route = route(unquote(route))
        p = beside(unquote(name) <> "late", 29, route)
        {client, instance} = aboard(GroupRun.enter(ctx.port, p), route)
        assert eventually(fn -> progress(p, quest) == 1 end)

        TestClient.close(client)

        assert eventually(fn ->
                 match?(
                   %{logged_out_at: %DateTime{}},
                   BezgelorDb.Instances.get_return(p.character.id)
                 )
               end)

        assert eventually(fn -> Instance.player_count(instance) == 0 end)
        unless unquote(stored), do: :ok = BezgelorDb.Instances.clear_return(p.character.id)

        # Empty for as long as an instance is kept: it closes by itself.
        later =
          System.monotonic_time(:millisecond) + Instances.Rules.reservation_ms() +
            Instances.Rules.empty_unload_ms()

        Manager.call({:tick, later + 1_000})
        assert eventually(fn -> not Enum.any?(Instances.list(), &(&1.key == instance)) end)

        client = GroupRun.enter(ctx.port, p)
        at = position({@farside, 1}, p)
        # Where the character stood when it pressed the transport, or at the transport itself.
        back = if unquote(stored), do: {x + 2.0, y, z}, else: place
        assert distance(at, back) < 1.0, "logged in at #{inspect(at)}"
        assert progress(p, quest) == 1

        # And the way in is open again.
        {client, again} = aboard(client, route)
        assert again != instance
        TestClient.close(client)
      end
    end

    test "#{side}: with no stored place the way out leads to the faction's own transport" do
      {faction, _transport, _quest, _zone, place} = route(unquote(route))

      assert %{world_id: @farside, position: ^place} =
               Instances.default_return(@space_madness, %{faction_id: faction})
    end
  end

  test "the transport and the captain who sends the Exiles to it stand apart" do
    {_, _, _, _, place} = @exile
    units = Instance.creatures_in_range({@farside, 1}, place, 30.0, false)
    [captain] = Enum.filter(units, &(&1.entity.creature_id == 46_027))
    assert distance(captain.entity.position, place) > 5.0
  end

  # From one place to another in steps a running player makes.
  defp walk(client, {ax, ay, az}, {bx, by, bz}) do
    steps = max(1, ceil(distance({ax, ay, az}, {bx, by, bz}) / 3.0))

    Enum.reduce(1..steps, client, fn i, c ->
      f = i / steps
      GroupRun.move(c, {ax + (bx - ax) * f, ay + (by - ay) * f, az + (bz - az) * f})
    end)
  end

  # The faction's Captain Tero in Farside and the place: the Exiles' 46027 gives 8794 (placed 2 m beside the
  # archive's sighting), the Dominion's 46001 gives 8793 (at its sighting).
  defp captain(:exile), do: {46_027, {4426.0, -708.5, -5597.0}}
  defp captain(:dominion), do: {46_001, {3977.0, -721.5, -5130.0}}

  defp route(:exile), do: @exile
  defp route(:dominion), do: @dominion
end
