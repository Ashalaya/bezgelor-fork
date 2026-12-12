defmodule BezgelorWorld.Travel.LogoutPositionTest do
  @moduledoc """
  Logout writes where the player is, whatever the character held in memory since login says. An
  in-world teleport saves its destination but leaves the session's character as it was at login, so
  a logout that writes only what differs from that character skips a value the player has come back
  to, and the row keeps the teleport's.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{Connection, Teleport}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, EntityCommandHandler}
  alias BezgelorProtocol.Handler.{MovementControlAckHandler, WorldEntryHandler}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Zone.InstanceSupervisor
  alias BezgelorWorld.ZoneMapFixture, as: Fixture

  # QuestTestIsland: a small real world with no creature spawns.
  @world 625
  @start {10.0, 20.0, 30.0}
  # WorldZones of the fixture map: x 0..32 and x 32..64.
  @west 29
  @east 647

  setup do
    tmp = Path.join(System.tmp_dir!(), "bezgelor_logout_#{System.unique_integer([:positive])}")
    Fixture.write(tmp, "QuestTestIsland", %{{64, 64} => %{0 => @west, 1 => @east}})
    previous_dir = Application.get_env(:bezgelor_data, :terrain_dir)
    previous_trust = Application.get_env(:bezgelor_protocol, :trust_checks)
    Application.put_env(:bezgelor_data, :terrain_dir, tmp)
    Application.put_env(:bezgelor_protocol, :trust_checks, movement: [mode: :off])

    {:ok, account} =
      Accounts.create_account(
        "logout#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "LogoutRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {x, y, z} = @start

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Logouttester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: @world,
        world_zone_id: @west,
        location_x: x,
        location_y: y,
        location_z: z
      })

    on_exit(fn ->
      InstanceSupervisor.stop_instance(@world, 1)
      restore(:bezgelor_data, :terrain_dir, previous_dir)
      restore(:bezgelor_protocol, :trust_checks, previous_trust)
      File.rm_rf!(tmp)
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:reply_multi_world_encrypted, _, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    {:reply_multi_world_encrypted, _, state} = WorldEntryHandler.handle(<<>>, state)

    {:ok, state: state, id: character.id}
  end

  defp restore(app, key, nil), do: Application.delete_env(app, key)
  defp restore(app, key, value), do: Application.put_env(app, key, value)

  defp walk(state, positions) do
    Enum.reduce(positions, state, fn position, state ->
      {:ok, state} = EntityCommandHandler.handle(Wire.move(1, position), state)
      state
    end)
  end

  defp teleport_east(state) do
    {:ok, _, state} =
      Teleport.teleport_to(state, %{
        world_id: @world,
        zone_id: @east,
        position: {40.0, 20.0, 30.0}
      })

    {:ok, state} = MovementControlAckHandler.handle(<<1::little-32>>, state)
    state
  end

  test "walking back to the login place after a teleport saves that place at logout", %{
    state: state,
    id: id
  } do
    state = teleport_east(state)
    assert %{world_zone_id: @east, location_x: 40.0} = Characters.get_character(id)

    state = walk(state, [{36.0, 20.0, 30.0}, {30.0, 20.0, 30.0}, {20.0, 20.0, 30.0}, @start])
    _ = Connection.leave_world(state)

    saved = Characters.get_character(id)
    assert {saved.location_x, saved.location_y, saved.location_z} == @start
    assert saved.world_zone_id == @west
    assert saved.world_id == @world
  end

  test "back in the login zone, elsewhere in it: the zone is saved with the position", %{
    state: state,
    id: id
  } do
    state = teleport_east(state)
    state = walk(state, [{30.0, 20.0, 31.0}, {22.0, 20.0, 31.0}])
    _ = Connection.leave_world(state)

    saved = Characters.get_character(id)
    assert {saved.location_x, saved.location_y, saved.location_z} == {22.0, 20.0, 31.0}
    assert saved.world_zone_id == @west
  end

  test "save_position/2 writes what update_position/2 writes from a fresh row, in one statement",
       %{
         id: id
       } do
    attrs = %{
      location_x: 1.5,
      location_y: 2.5,
      location_z: 3.5,
      rotation_x: 0.5,
      rotation_y: 0.0,
      rotation_z: 0.0,
      world_id: @world,
      world_zone_id: @east
    }

    fields = Map.keys(attrs)
    original = Characters.get_character(id)

    {:ok, _} = Characters.update_position(original, attrs)
    old_way = Map.take(Characters.get_character(id), fields)

    :ok = Characters.save_position(id, Map.new(fields, &{&1, Map.get(original, &1)}))
    test = self()
    handler = "logout-position-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:bezgelor_db, :repo, :query],
      fn _, _, meta, _ -> if self() == test, do: send(test, {:query, meta.query}) end,
      nil
    )

    :ok = Characters.save_position(id, attrs)
    :telemetry.detach(handler)

    assert_received {:query, "UPDATE " <> _}
    refute_received {:query, _}
    assert Map.take(Characters.get_character(id), fields) == old_way
    assert Characters.save_position(-1, attrs) == {:error, :not_found}
  end

  test "movement writes the first place at once (periodic save), the rest at logout", %{
    state: state,
    id: id
  } do
    state = walk(state, [{12.0, 20.0, 30.0}, {14.0, 20.0, 30.0}])
    BezgelorDb.WriteBehind.flush(id)
    # The second move is inside the 5 s interval: not written until logout.
    assert %{location_x: 12.0} = Characters.get_character(id)

    _ = Connection.leave_world(state)
    assert %{location_x: 14.0} = Characters.get_character(id)
  end
end
