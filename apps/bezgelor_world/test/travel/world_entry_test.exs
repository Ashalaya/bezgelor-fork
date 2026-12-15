defmodule BezgelorWorld.Travel.WorldEntryTest do
  @moduledoc """
  F7: the per-player login packets come from one place (MapEntry) and world
  entry is idempotent: the player's first ServerEntityCreate carries its real
  health; entering again (a duplicate ClientEnteredWorld, a teleport) leaves one
  registration everywhere and repeats nothing the map entry sent.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{Connection, MapEntry, Teleport}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Spell.PlayerProperties
  alias BezgelorWorld.WorldManager
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @world 625

  setup do
    {:ok, account} = Accounts.create_account("entry#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "EntryRealm", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Entrytester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        level: 12,
        world_id: @world,
        world_zone_id: 0,
        location_x: 1.0,
        location_y: 2.0,
        location_z: 3.0
      })

    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)

    state = %Connection{connection_type: :world, state: :authenticated, buffer: <<>>, session_data: %{account_id: account.id}}
    {:ok, character: character, state: state}
  end

  test "the player's own ServerEntityCreate has its real maximum health, not a placeholder", %{character: character} do
    expected = PlayerProperties.max_health(PlayerProperties.for_character(character, []))
    assert expected != 200 + 50 * 12

    spawn = MapEntry.entity_spawn(character, %{world_id: @world, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}}, [])
    assert spawn.max_health == expected

    packet = ServerEntityCreate.from_character(character, spawn)
    assert {0, _, ^expected} = List.keyfind(packet.stats, 0, 0)
    assert [{7, base, value}] = packet.properties
    assert trunc(base) == expected and trunc(value) == expected

    # Others see the zone's current vitals (a wounded player).
    wounded = ServerEntityCreate.from_character(character, Map.merge(spawn, %{health: 10}))
    assert {0, _, 10} = List.keyfind(wounded.stats, 0, 0)

    # A dead one is created dead (Health 0: the client puts it in the dead pose), but a
    # health of 0 without `dead` is no reason to (the fallback stays).
    dead = ServerEntityCreate.from_character(character, Map.merge(spawn, %{health: 0, dead: true}))
    assert {0, _, 0} = List.keyfind(dead.stats, 0, 0)
    unknown = ServerEntityCreate.from_character(character, Map.merge(spawn, %{health: 0}))
    assert {0, _, ^expected} = List.keyfind(unknown.stats, 0, 0)
  end

  test "entering twice, and teleporting within the world, leaves one registration", %{character: character, state: state} do
    {:reply_multi_world_encrypted, map_packets, state} = CharacterSelectHandler.handle(<<character.id::little-64>>, state)
    guid = EntityId.player(character.id)
    own_creates = fn packets -> Enum.filter(packets, &match?({:server_entity_create, <<^guid::little-32, _::bitstring>>}, &1)) end

    # The map entry carries the player's entity once.
    assert length(own_creates.(map_packets)) == 1

    {:reply_multi_world_encrypted, entry_packets, state} = WorldEntryHandler.handle(<<>>, state)
    # World entry doesn't send it again (NF AddVisible(self) is in OnAddToMap).
    assert own_creates.(entry_packets) == []

    {:reply_multi_world_encrypted, _again, state} = WorldEntryHandler.handle(<<>>, state)
    assert Instance.player_count({@world, 1}) == 1
    assert state.session_data.zone_key == {@world, 1}
    assert WorldManager.get_session_by_character(character.id)

    # Within the world: moved in place (no world change), still registered once.
    {:ok, _packets, state} = Teleport.teleport_to(state, %{world_id: @world, position: {5.0, 2.0, 3.0}})
    assert state.session_data.zone_key == {@world, 1}
    assert Instance.player_count({@world, 1}) == 1
    assert {:ok, %{position: {5.0, 2.0, 3.0}}} = Instance.get_entity({@world, 1}, guid)

    # The full world change (a location with world_change: true) re-enters once too.
    {:ok, _packets, state} =
      Teleport.teleport_to(state, %{
        world_id: @world,
        position: {6.0, 2.0, 3.0},
        world_change: true
      })

    refute Map.has_key?(state.session_data, :zone_key)
    {:reply_multi_world_encrypted, _p, state} = WorldEntryHandler.handle(<<>>, state)
    assert Instance.player_count({@world, 1}) == 1
    assert {:ok, %{position: {6.0, 2.0, 3.0}, health: h, max_health: h}} = Instance.get_entity({@world, 1}, guid)
    assert h == PlayerProperties.max_health(PlayerProperties.for_character(character, []))

    _ = Connection.leave_world(state)
    assert Instance.player_count({@world, 1}) == 0
  end
end
