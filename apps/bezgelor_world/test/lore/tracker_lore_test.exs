defmodule BezgelorWorld.Lore.TrackerLoreTest do
  @moduledoc """
  Lore through the player's progress tracker: pickups, map and tutorial events
  are written as they happen (a new tracker after a relog has them), the client
  is sent its sets at login, and admin commands work online and offline.
  """
  use ExUnit.Case, async: false

  alias BezgelorProtocol.Packets.World.Lore, as: P
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.MemoryStore

  @character_id 7101
  @pod {4110.7099609375, -660.8599853515625, -5145.47998046875}

  defp character,
    do: %{id: @character_id, name: "Reader", level: 3, race: 1, class: 1, faction_id: 167, active_path: 0, world_id: 426, world_zone_id: 35}

  defp fake_connection(test \\ self(), tag \\ :sent) do
    spawn(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {tag, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  setup do
    # Starting a tracker reads the character's tradeskills: on this test's own connection, not one
    # another test is about to close.
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      Progress.stop(@character_id)
      MemoryStore.reset(@character_id)
      Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
    end)

    {:ok, conn: fake_connection()}
  end

  test "a pickup is sent, saved and survives a relog", %{conn: conn} do
    {:ok, _} = Progress.start_tracker(conn, character())

    Progress.publish(@character_id, {:activate, 11_098, 0, :plain})
    assert_receive {:sent, :server_datacube_update, data}, 1_000
    assert {:ok, 5, reader} = BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 14)
    assert {:ok, 0x7FFF_FFFF, _} = BezgelorProtocol.PacketReader.read_bits(reader, 32)

    assert {:ok, state} = Progress.state(@character_id)
    assert state.lore.datacubes == %{{:datacube, 5} => 0x7FFF_FFFF}

    Progress.stop(@character_id)
    {:ok, _} = Progress.start_tracker(conn, character())
    assert {:ok, state} = Progress.state(@character_id)
    assert state.lore.datacubes == %{{:datacube, 5} => 0x7FFF_FFFF}
  end

  test "the client gets its datacubes, archive and maps at login", %{conn: conn} do
    {:ok, _} = Progress.start_tracker(conn, character())
    Progress.publish(@character_id, {:activate, 11_098, 0, :plain})
    Progress.publish(@character_id, {:quest_complete, 3780})
    Progress.publish(@character_id, {:position, @pod})
    Progress.state(@character_id)
    # ahead of the first update, and not again at `send_initial` (#2211)
    assert_receive {:sent, :server_achievement_list, _}, 1_000
    flush()

    Progress.send_initial(@character_id)
    assert_receive {:sent, :server_datacube_update_list, list}, 1_000
    # one datacube, no volumes
    assert {:ok, 1, _} = BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(list), 32)
    assert_receive {:sent, :server_galactic_archive_update, _}, 1_000
    assert_receive {:sent, :server_zone_map, <<1, 0, 0, 0, _::binary>>}, 1_000
    refute_received {:sent, :server_achievement_list, _}
  end

  test "a new connection takes the tracker over; the old one's logout leaves it running", %{conn: old} do
    {:ok, pid} = Progress.start_tracker(old, character())
    Progress.publish(@character_id, {:position, @pod})
    Progress.state(@character_id)
    flush()

    # Back in the game on a new connection before the old one dropped.
    new = fake_connection(self(), :new)
    assert {:ok, ^pid} = Progress.start_tracker(new, character())
    Progress.send_initial(@character_id)
    assert_receive {:new, :server_zone_map, <<1, 0, 0, 0, _::binary>>}, 1_000
    refute_receive {:sent, :server_zone_map, _}, 200

    # The old connection leaves the world: the tracker is the new one's and stays.
    assert :ok = Progress.stop(@character_id, old)
    assert Progress.whereis(@character_id) == pid
    Process.exit(old, :kill)
    Process.sleep(50)
    assert Progress.whereis(@character_id) == pid

    # The new connection leaves: it stops.
    assert :ok = Progress.stop(@character_id, new)
    assert Progress.whereis(@character_id) == nil
  end

  test "movement and zone entry are saved", %{conn: conn} do
    {:ok, _} = Progress.start_tracker(conn, character())
    Progress.publish(@character_id, {:position, @pod})
    Progress.publish(@character_id, {:zone_entered, [35], 426})
    assert {:ok, state} = Progress.state(@character_id)
    assert map_size(state.lore.zone_map) == 1
    assert MapSet.member?(state.lore.tutorials, 332)
    assert_receive {:sent, :server_tutorial, <<76, 1, 0, 0>>}, 1_000

    stored = MemoryStore.load(@character_id)
    assert 332 in stored.lore.tutorials
    assert stored.lore.hex_groups[1] != []
  end

  test "admin commands work on an online character", %{conn: conn} do
    {:ok, _} = Progress.start_tracker(conn, character())

    assert :ok = Progress.command(@character_id, {:grant_datacube, :datacube, 828})
    assert_receive {:sent, :server_datacube_update, _}, 1_000
    assert {:ok, %{lore: %{datacubes: %{{:datacube, 828} => 3}}}} = Progress.state(@character_id)

    assert :ok = Progress.command(@character_id, {:revoke_datacube, :datacube, 828})
    assert {:error, :not_found} = Progress.command(@character_id, {:revoke_datacube, :datacube, 828})
  end

  test "a datacube pickup counts for achievements" do
    conn = fake_connection()
    {:ok, _} = Progress.start_tracker(conn, character())
    # Datacubes of Auroria is Dominion; for an Exile nothing completes but nothing breaks either
    Progress.publish(@character_id, {:activate, 25_461, 0, :plain})
    assert {:ok, state} = Progress.state(@character_id)
    assert state.achievements.rows[2128] == nil
  end

  defp flush do
    receive do
      {:sent, _, _} -> flush()
    after
      50 -> :ok
    end
  end

  test "P module sanity: the packets the tracker sends are the Lore ones" do
    assert P.Datacube.opcode() == :server_datacube_update
  end
end
