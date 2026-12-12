defmodule BezgelorWorld.Travel.LogoutMidairTest do
  @moduledoc """
  A player who closes the game window (a disconnect, or a logout) while falling is put back where
  the fall began, not in mid-air. The periodic save skips a place in mid-air; the logout and
  disconnect write must skip it too, and keep the last grounded place.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms, WriteBehind}
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, EntityCommandHandler}
  alias BezgelorProtocol.Handler.WorldEntryHandler
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Zone.InstanceSupervisor
  alias BezgelorWorld.ZoneMapFixture, as: Fixture

  # QuestTestIsland, as in logout_position_test: a small real world with no creature spawns.
  @world 625
  @west 29

  setup do
    tmp = Path.join(System.tmp_dir!(), "bezgelor_midair_#{System.unique_integer([:positive])}")
    Fixture.write(tmp, "QuestTestIsland", %{{64, 64} => %{0 => @west, 1 => 647}})
    previous_dir = Application.get_env(:bezgelor_data, :terrain_dir)
    previous_trust = Application.get_env(:bezgelor_protocol, :trust_checks)
    Application.put_env(:bezgelor_data, :terrain_dir, tmp)
    Application.put_env(:bezgelor_protocol, :trust_checks, movement: [mode: :off])

    {:ok, account} =
      Accounts.create_account("midair#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "MidairRealm", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Midairtester#{System.unique_integer([:positive])}",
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

  # One move, with the periodic save due at once (in play it is due every 5 s).
  defp step(state, position) do
    state = put_in(state.session_data[:last_position_save], nil)
    {:ok, state} = EntityCommandHandler.handle(Wire.move(1, position), state)
    state
  end

  defp place(id) do
    %{location_x: x, location_y: y, location_z: z} = Characters.get_character(id)
    {x, y, z}
  end

  test "closing the window mid-fall puts the player back at the ledge, not in mid-air", %{
    state: state,
    id: id
  } do
    # Stands on the ledge: a grounded place, saved by the periodic save.
    state = step(state, {12.0, 20.0, 30.0})
    WriteBehind.flush(id)
    assert place(id) == {12.0, 20.0, 30.0}

    # Steps off: 6 m down in one packet. Mid-air; the periodic save must not store it.
    state = step(state, {12.0, 14.0, 30.0})
    WriteBehind.flush(id)
    assert place(id) == {12.0, 20.0, 30.0}

    # The window is closed before landing: the disconnect path writes the place.
    _ = Connection.leave_world(state)

    assert place(id) == {12.0, 20.0, 30.0}
  end

  test "a zone too busy to answer at once does not cost a grounded player the logout place", %{
    state: state,
    id: id
  } do
    state = step(state, {12.0, 20.0, 30.0})
    WriteBehind.flush(id)

    # A walk of 2 m with the periodic save not due: only the logout can write this place.
    {:ok, state} = EntityCommandHandler.handle(Wire.move(1, {14.0, 20.0, 30.0}), state)
    WriteBehind.flush(id)
    assert place(id) == {12.0, 20.0, 30.0}

    # The zone is held for longer than the one-off mid-air question waits (100 ms); the
    # logout still asks it, and the place the player stands on must be written.
    zone = GenServer.whereis(BezgelorWorld.Zone.Instance.via_tuple(@world, 1))
    :ok = :sys.suspend(zone)
    Task.start(fn -> Process.sleep(300) && :sys.resume(zone) end)

    _ = Connection.leave_world(state)

    assert place(id) == {14.0, 20.0, 30.0}
  end
end
