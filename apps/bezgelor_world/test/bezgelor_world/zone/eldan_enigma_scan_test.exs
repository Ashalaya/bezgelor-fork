defmodule BezgelorWorld.Zone.EldanEnigmaScanTest do
  @moduledoc """
  "ARCHAEOLOGY: Eldan Enigma" (Scientist ScanChecklist 1365, Levian Bay) is completed with the
  scanbot in Security Hub Sigma (#1018): the relays that stand in its area (WorldLocation2 19383)
  are scanned one after another and the mission completes at its checklist's count of six.
  Players stopped at two of six (33%): the world stood only two relays there.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.MemoryStore

  @moduletag :path_missions

  @levian_bay_world 1387
  @levian_bay 1304
  @dominion 166
  @eldan_enigma 1365
  @relay 26_756
  # WorldLocation2 19383, the mission's area (radius 220)
  @sigma {-1767.485, -1054.525, -5933.929}
  @sigma_radius 220.0

  defp mission_update(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, _} = PacketReader.read_bits(r, 32)
    %{id: id, completed: completed == 1, flags: flags}
  end

  defp await_mission(mission, timeout) do
    case mission_update(await_packet(:server_path_mission_update, timeout)) do
      %{id: ^mission} = update -> update
      _ -> await_mission(mission, timeout)
    end
  end

  defp move_to(zone, guid, position) do
    {world, instance} = zone

    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fn state ->
      put_in(state.entities[guid].position, position)
    end)
  end

  test "the scanbot scans six relays in Security Hub Sigma and completes Eldan Enigma" do
    id = 9_101_365
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @levian_bay_world,
        instance_id: 870_000 + System.unique_integer([:positive])
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: @sigma,
        character: [active_path: 2, world_zone_id: @levian_bay, faction_id: @dominion, level: 5]
      )

    _ = collect_packets(300)

    relays = creatures_of(zone, @relay, @sigma, @sigma_radius)
    assert length(relays) >= 6, "#{length(relays)} relays stand in Security Hub Sigma"

    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    _ = await_packet(:server_path_scientist_scanbot_state, 30_000)

    final =
      relays
      |> Enum.take(6)
      |> Enum.with_index(1)
      |> Enum.reduce(nil, fn {relay, n}, _ ->
        {x, y, z} = relay.entity.position
        move_to(zone, guid, {x + 2.0, y, z})
        Instance.set_target(zone, guid, relay.entity.guid)
        update = await_mission(@eldan_enigma, 60_000)
        assert count_bits(update.flags) == n
        update
      end)

    assert final.completed
    assert MemoryStore.dump(id).missions[@eldan_enigma].completed
  end

  defp count_bits(0), do: 0
  defp count_bits(n), do: Bitwise.band(n, 1) + count_bits(Bitwise.bsr(n, 1))
end
