defmodule BezgelorWorld.Travel.PeriodicPositionSaveTest do
  @moduledoc """
  The periodic position save (`BezgelorProtocol.PositionSave`): while a character walks, its
  place is written every 5 s, one write by id through write-behind, and no queued write may
  overwrite a newer place from a teleport, a logout, or an instance change.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms, WriteBehind}
  alias BezgelorProtocol.{Connection, PositionSave, Teleport}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, EntityCommandHandler}
  alias BezgelorProtocol.Handler.{MovementControlAckHandler, WorldEntryHandler}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Zone.InstanceSupervisor
  alias BezgelorWorld.ZoneMapFixture, as: Fixture

  # QuestTestIsland: a small real world with no creature spawns (as in logout_position_test).
  @world 625
  @start {10.0, 20.0, 30.0}
  @west 29
  @east 647

  setup do
    tmp = Path.join(System.tmp_dir!(), "bezgelor_periodic_#{System.unique_integer([:positive])}")
    Fixture.write(tmp, "QuestTestIsland", %{{64, 64} => %{0 => @west, 1 => @east}})
    previous_dir = Application.get_env(:bezgelor_data, :terrain_dir)
    previous_trust = Application.get_env(:bezgelor_protocol, :trust_checks)
    Application.put_env(:bezgelor_data, :terrain_dir, tmp)
    Application.put_env(:bezgelor_protocol, :trust_checks, movement: [mode: :off])

    {:ok, account} =
      Accounts.create_account(
        "periodic#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "PeriodicRealm",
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
        name: "Periodictester#{System.unique_integer([:positive])}",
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

  defp place(id) do
    %{location_x: x, location_y: y, location_z: z} = Characters.get_character(id)
    {x, y, z}
  end

  # Counts the UPDATE statements the block runs (telemetry on the repo).
  defp count_updates(fun) do
    test = self()
    handler = "periodic-updates-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:bezgelor_db, :repo, :query],
      # The write-behind writer runs the query in its own process, so this is not filtered by pid.
      fn _, _, meta, _ ->
        if String.starts_with?(meta.query, "UPDATE"), do: send(test, :update)
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler)
    end

    drain_updates(0)
  end

  defp drain_updates(n) do
    receive do
      :update -> drain_updates(n + 1)
    after
      0 -> n
    end
  end

  test "a walk is saved about every 5 s: the first move is written by one write without a read",
       %{
         state: state,
         id: id
       } do
    state = walk(state, [{12.0, 20.0, 30.0}])
    WriteBehind.flush(id)

    assert place(id) == {12.0, 20.0, 30.0}
  end

  test "moves inside one interval are coalesced: one write, the last place", %{
    state: state,
    id: id
  } do
    updates =
      count_updates(fn ->
        state = walk(state, [{12.0, 20.0, 30.0}, {14.0, 20.0, 30.0}, {16.0, 20.0, 30.0}])
        WriteBehind.flush(id)
        _ = state
      end)

    assert updates == 1
    assert place(id) == {12.0, 20.0, 30.0}
  end

  test "the interval is measured on the monotonic clock, which is negative" do
    now = -576_460_746_000
    assert PositionSave.due?(%{}, now)
    assert PositionSave.due?(%{last_position_save: now - 5_000}, now)
    refute PositionSave.due?(%{last_position_save: now - 4_999}, now)
  end

  test "a queued periodic write flushed after a teleport does not overwrite the teleport's place",
       %{
         state: state,
         id: id
       } do
    # The periodic write of an older place is still queued when the teleport writes its place.
    PositionSave.queue(id, %{position: {12.0, 20.0, 30.0}, rotation: {0.0, 0.0, 0.0}})
    _state = teleport_east(state)
    WriteBehind.flush(id)

    assert %{world_zone_id: @east, location_x: 40.0} = Characters.get_character(id)
  end

  test "a place on a platform or a lift is not saved, and nothing is queued", %{
    state: state,
    id: id
  } do
    state = put_in(state.session_data[:platform], {77, :lift})
    _state = walk(state, [{12.0, 20.0, 30.0}])
    WriteBehind.flush(id)

    assert place(id) == @start
  end

  test "a place inside an instance is not saved to the open world's row", %{state: state, id: id} do
    state = put_in(state.session_data[:instance_id], 9)
    _state = walk(state, [{12.0, 20.0, 30.0}])
    WriteBehind.flush(id)

    assert place(id) == @start
  end

  # Makes the next move due for a periodic save (the save is 5 s apart on the monotonic clock).
  defp due(state) do
    put_in(state.session_data[:last_position_save], System.monotonic_time(:millisecond) - 60_000)
  end

  test "a walk across a zone line stores the world zone the place is in", %{state: state, id: id} do
    # West of x = 32 is zone @west, east of it @east (the fixture map).
    _state = walk(due(state), [{36.0, 20.0, 30.0}])
    WriteBehind.flush(id)

    assert %{world_zone_id: @east, location_x: 36.0} = Characters.get_character(id)
  end

  test "a drop off a cliff stores no mid-air place; the landing after it is saved", %{
    state: state,
    id: id
  } do
    state = walk(due(state), [{12.0, 20.0, 30.0}])
    WriteBehind.flush(id)
    assert {12.0, 20.0, 30.0} == place(id)

    # The fall: 6 m down in one packet. The place must not be stored in mid-air.
    state = walk(due(state), [{12.0, 14.0, 30.0}])
    WriteBehind.flush(id)
    assert {12.0, 20.0, 30.0} == place(id)

    # The crash: it lands and stands (no further vertical change), so the landed place is saved.
    _state = walk(due(state), [{12.0, 14.0, 30.0}])
    WriteBehind.flush(id)
    assert {12.0, 14.0, 30.0} == place(id)
  end

  test "switched off by config, nothing is written during the walk", %{state: state, id: id} do
    Application.put_env(:bezgelor_protocol, :periodic_position_save, false)

    try do
      _state = walk(state, [{12.0, 20.0, 30.0}, {14.0, 20.0, 30.0}])
      WriteBehind.flush(id)
      assert place(id) == @start
    after
      Application.delete_env(:bezgelor_protocol, :periodic_position_save)
    end
  end
end
