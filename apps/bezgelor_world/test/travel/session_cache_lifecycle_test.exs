defmodule BezgelorWorld.Travel.SessionCacheLifecycleTest do
  @moduledoc """
  The inventory session cache (`BezgelorDb.WriteBehind`, "The session cache") follows the
  connection: character select (world entry) opens and fills it, logout and disconnect
  (`Connection.leave_world/2`) drop it, and a reconnect seeds what the database has by then.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms, WriteBehind}
  alias BezgelorDb.WriteBehind.Tables
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Inventory, TestHelpers, WorldManager}
  alias BezgelorWorld.Zone.InstanceSupervisor
  alias BezgelorWorld.ZoneMapFixture, as: Fixture

  # QuestTestIsland: a small real world with no creature spawns.
  @world 625
  @west 29
  @east 647

  # Item 175 does not stack; 50873 is a level 5 weapon; 5465 a greatsword.
  @single 175
  @weapon 50_873
  @sword 5465

  setup do
    tmp =
      Path.join(System.tmp_dir!(), "bezgelor_session_cache_#{System.unique_integer([:positive])}")

    Fixture.write(tmp, "QuestTestIsland", %{{64, 64} => %{0 => @west, 1 => @east}})
    previous_dir = Application.get_env(:bezgelor_data, :terrain_dir)
    previous_trust = Application.get_env(:bezgelor_protocol, :trust_checks)
    Application.put_env(:bezgelor_data, :terrain_dir, tmp)
    Application.put_env(:bezgelor_protocol, :trust_checks, movement: [mode: :off])

    {:ok, account} =
      Accounts.create_account(
        "cache#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "CacheRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Cachetester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: @world,
        world_zone_id: @west,
        location_x: 10.0,
        location_y: 20.0,
        location_z: 30.0
      })

    on_exit(fn ->
      InstanceSupervisor.stop_instance(@world, 1)
      restore(:bezgelor_data, :terrain_dir, previous_dir)
      restore(:bezgelor_protocol, :trust_checks, previous_trust)
      File.rm_rf!(tmp)
    end)

    # Start the zone the way world entry does, and wait out its spawn load (`handle_continue`),
    # so that world entry's 10 s enter call does not also cover the zone's start on a busy host.
    {:ok, zone} = InstanceSupervisor.get_or_start_instance(@world, 1)
    :sys.get_state(zone, 60_000)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, state: state, id: character.id}
  end

  defp restore(app, key, nil), do: Application.delete_env(app, key)
  defp restore(app, key, value), do: Application.put_env(app, key, value)

  defp enter_world(state, id) do
    {:reply_multi_world_encrypted, _, state} =
      CharacterSelectHandler.handle(<<id::little-64>>, state)

    {:reply_multi_world_encrypted, _, state} = WorldEntryHandler.handle(<<>>, state)
    state
  end

  defp item_ids(id),
    do: id |> Inventory.load() |> Inventory.items() |> Enum.map(& &1.item_id) |> Enum.sort()

  test "world entry opens the cache and fills it; logout drops it", %{state: state, id: id} do
    assert :closed = Tables.session_read(id, :inventory)

    state = enter_world(state, id)
    assert {:hit, _, _} = Tables.session_read(id, :inventory)
    assert WriteBehind.session?(id)

    _ = Connection.leave_world(state)
    assert :closed = Tables.session_read(id, :inventory)
    refute WriteBehind.session?(id)
  end

  test "what the zone looted is in the cache while in the world, and in the database after logout",
       %{state: state, id: id} do
    state = enter_world(state, id)

    {:ok, model} = Inventory.create(Inventory.load(id), @weapon, 1, :loot)
    {:ok, _} = Inventory.commit(model, write_behind: true, emit: false)
    assert @weapon in item_ids(id)

    _ = Connection.leave_world(state)

    assert :closed = Tables.session_read(id, :inventory)
    assert @weapon in item_ids(id)
    assert @weapon in Enum.map(BezgelorDb.Inventory.get_items(id), & &1.item_id)
  end

  test "a reconnect seeds what the database has by then, not what the last session cached",
       %{state: state, id: id} do
    state = enter_world(state, id)
    {:ok, model} = Inventory.create(Inventory.load(id), @single, 1, :loot)
    {:ok, _} = Inventory.commit(model, write_behind: true, emit: false)

    state = Connection.leave_world(state)
    assert :closed = Tables.session_read(id, :inventory)

    # The character counts as online until the session manager has handled the end of the session (a message to it).
    TestHelpers.wait_until(fn -> WorldManager.get_session_by_character(id) == nil end)

    # While the character is out of the world its items change (a grant by an admin).
    assert :ok = BezgelorWorld.Portal.grant_item(id, @sword, 1)

    _state = enter_world(state, id)
    assert {:hit, cached, _} = Tables.session_read(id, :inventory)
    assert cached |> Enum.map(& &1.item_id) |> Enum.sort() == Enum.sort([@single, @sword])
    assert item_ids(id) == Enum.sort([@single, @sword])
  end

  test "the cache goes with the connection process even when it never says goodbye",
       %{state: state, id: id} do
    test = self()

    pid =
      spawn(fn ->
        _ = enter_world(state, id)
        send(test, :entered)

        receive do
          :stop -> :ok
        end
      end)

    assert_receive :entered, 10_000
    assert {:hit, _, _} = Tables.session_read(id, :inventory)

    ref = Process.monitor(pid)
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^ref, _, _, _}

    assert Enum.any?(1..100, fn _ ->
             Process.sleep(20)
             Tables.session_read(id, :inventory) == :closed
           end)
  end
end
