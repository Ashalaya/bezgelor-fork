defmodule BezgelorWorld.E2E.LoreSessionTest do
  @moduledoc """
  End to end through the real world listener with `BezgelorWorld.TestClient`
  (every packet the server sends is checked by the real client's parser):
  picking up a journal, the zone welcome tutorial, the Galactic Archive, the
  zone map, and what a relog restores.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient

  @moduletag timeout: 180_000

  # Next to the Deployment Orders journal (creature 37235, volume 39) in the Northern Wilds
  @position {4066.0, -676.0, -5237.0}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_lore_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_lore_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_lore_listener)}
  end

  defp new_character(world_id, position, zone \\ 647) do
    email = "lore#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {x, y, z} = position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Reader#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: world_id,
        world_zone_id: zone,
        location_x: x,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character}
  end

  defp log_in(port, who) do
    port
    |> TestClient.connect()
    |> TestClient.hello_realm(who.account.id, who.session_key, who.email)
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  defp enter_world(client, character) do
    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    client
  end

  defp bits(payload, widths) do
    {values, _} =
      Enum.map_reduce(widths, PacketReader.new(payload), fn w, reader ->
        {:ok, v, reader} = PacketReader.read_bits(reader, w)
        {v, reader}
      end)

    values
  end

  test "a journal, the welcome tutorial, the archive and the map, and what a relog restores", %{port: port} do
    # Stored in the zone it stands in (648, the map's zone there; its parent is 35, the Northern Wilds).
    who = new_character(426, @position, 648)
    client = port |> log_in(who) |> enter_world(who.character)

    # -- the zone welcome tutorial: entering the world enters the zone (WorldZone.entry_complete/1) --
    {client, tutorial} = TestClient.expect(client, :server_tutorial)
    assert [332] = bits(tutorial, [32])
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    # -- the journal: ClientActivateUnitCast (cast id, unit id) --
    journal =
      BezgelorWorld.CreatureManager.get_creatures_in_range(426, @position, 100.0)
      |> Enum.find(&(&1.entity.creature_id == 37_235))

    assert journal, "the Deployment Orders journal is not near the test position"

    client = TestClient.send_packet(client, :client_activate_unit_cast, <<1::little-32, journal.entity.guid::little-32>>)
    {client, update} = TestClient.expect(client, :server_datacube_volume_update)
    assert [39, 1] = bits(update, [14, 32])

    # ClientZoneChange (previous 0, new 35, the Northern Wilds), for the relog below
    zone_change = PacketWriter.new() |> PacketWriter.write_bits(0, 15) |> PacketWriter.write_bits(35, 15) |> PacketWriter.to_binary()

    # -- the Galactic Archive: a quest opens entries, the client reads the article --
    BezgelorWorld.Progress.publish(who.character.id, {:quest_complete, 3780})
    {client, archive} = TestClient.expect(client, :server_galactic_archive_update)
    assert [_article, unlocked, 0] = bits(archive, [14, 32, 32])
    assert Bitwise.band(unlocked, Bitwise.bsl(1, 31)) != 0

    [article | _] = bits(archive, [14])
    viewed = PacketWriter.new() |> PacketWriter.write_bits(article, 14) |> PacketWriter.to_binary()
    # (the quest opened entries of three articles: their updates arrive together)
    {client, _} = TestClient.collect(client, 300)
    client = TestClient.clear(client)
    client = TestClient.send_packet(client, :client_galactic_archive_viewed, viewed)
    {client, echoed} = TestClient.expect(client, :server_galactic_archive_update)
    assert [^article, ^unlocked, ^unlocked] = bits(echoed, [14, 32, 32])

    # -- the zone map: walking at the crash site --
    player = BezgelorCore.EntityId.player(who.character.id)
    :ok = BezgelorWorld.Zone.Instance.player_moved({426, 1}, player, {4110.7099609375, -660.86, -5145.48}, {0.0, 0.0, 0.0})
    {client, map} = TestClient.expect(client, :server_zone_map)
    assert <<1, 0, 0, 0, _::binary>> = map

    # everything is in the database
    assert {:ok, state} = BezgelorWorld.Progress.state(who.character.id)
    assert state.lore.datacubes == %{{:volume, 39} => 1}
    TestClient.close(client)

    # -- relog: the client gets its sets back and no second tutorial --
    BezgelorWorld.Progress.stop(who.character.id)
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, _} = Accounts.update_session_key(who.account, Base.encode16(session_key))
    who = %{who | session_key: session_key}

    client = port |> log_in(who) |> enter_world(who.character)
    {client, list} = TestClient.expect(client, :server_datacube_update_list)
    # 0 datacubes, 1 volume (39, progress 1)
    assert [0, 1, 39, 1] = bits(list, [32, 32, 14, 32])
    {client, _} = TestClient.expect(client, :server_galactic_archive_update)
    {client, _} = TestClient.expect(client, :server_zone_map)

    client = TestClient.send_packet(client, :client_zone_change, zone_change)
    {client, packets} = TestClient.collect(client, 1_000)
    refute :server_tutorial in Enum.map(packets, &elem(&1, 0))
    TestClient.close(client)
  end

  test "a datacube with no activate spell: ClientActivateUnit", %{port: port} do
    who = new_character(426, @position)
    client = port |> log_in(who) |> enter_world(who.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    # Primal Disruptor, brought next to the player
    disruptor =
      BezgelorWorld.CreatureManager.get_creatures_in_range(426, {4093.3, -689.3, -5942.7}, 50.0)
      |> Enum.find(&(&1.entity.creature_id == 11_098))

    assert disruptor
    {x, y, z} = @position
    :ok = BezgelorWorld.Zone.Instance.update_creature({426, 1}, disruptor.entity.guid, fn c -> %{c | entity: %{c.entity | position: {x + 2.0, y, z}}} end)

    client = TestClient.send_packet(client, :client_activate_unit, <<disruptor.entity.guid::little-32>>)
    {client, update} = TestClient.expect(client, :server_datacube_update)
    assert [5, 0x7FFF_FFFF] = bits(update, [14, 32])
    TestClient.close(client)
  end
end
