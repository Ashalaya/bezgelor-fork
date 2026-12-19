defmodule BezgelorWorld.E2E.StarchaserTransportSessionTest do
  @moduledoc """
  "Expedition: The Starchaser" over the wire, there and back, for both factions: the transport ship in Farside (world
  1421; Creature2 46003 at the Exiles' Touchdown Site Bravo, 51705 at the Dominion's Sovereign's Landing, InstancePortal
  60, type 1: no game mode dialog) takes a character into Space Madness (world 2149), the arrival counts the quest's step
  (8794 for the Exiles, 8793 for the Dominion: EnterZone 2411, Space Station Venture), and the shuttle's way out
  (Creature2 46014, "Leave Space Station Venture") brings the character back to the transport.

  The unit names level 29 (its `prerequisiteIdAnimState`), one below its portal, as the quest does.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 600_000

  @farside 1421
  @space_madness 2149
  @way_out 46_014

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

  # A character two metres from its faction's transport, holding the quest.
  defp beside(name, level, {faction, _unit, quest, zone, {x, y, z}}) do
    p = GroupRun.player(name, 1, 1, level, faction, at: {@farside, zone, {x + 2.0, y, z}})
    MemoryStore.reset(p.character.id)
    on_exit(fn -> MemoryStore.reset(p.character.id) end)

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

  defp route(:exile), do: @exile
  defp route(:dominion), do: @dominion
end
