defmodule BezgelorWorld.E2E.LiveEventPlugsSessionTest do
  @moduledoc """
  A live event's plugs over real TCP sessions (docs/design/live-events.md, "The city plugs"): they
  come with the map entry of a login and of a teleport, before the client says it has loaded; a GM's
  `/c holiday winterfest off` takes them away from everybody in the city and `on` brings them back;
  another capital has its own; a relog gets them again; an instance has none.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.GroupRun, only: [change_world: 1, chat: 2, player: 6]
  import BezgelorWorld.LivePlugWire

  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, LiveEvents, TestClient}
  alias BezgelorWorld.Zone.InstanceSupervisor

  @moduletag timeout: 900_000

  @capitals [51, 22]
  @thayd {51, 4408, {3717.6, -837.912, -1638.79}}
  @illium "!teleport coordinates -3485 -884 -991 22"
  @back "!teleport coordinates 3717 -837 -1638 51"

  @thayd_rows [{1970, 3242, 62}, {1976, 3245, 63}]
  @illium_rows [{2293, 3244, 62}]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_live_plugs_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_live_plugs_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_live_plugs_listener)}
  end

  setup do
    quiet_events()
    old = Application.fetch_env(:bezgelor_world, :gm_commands_for_all)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      case old do
        {:ok, v} -> Application.put_env(:bezgelor_world, :gm_commands_for_all, v)
        :error -> Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      end

      for i <- Instances.list(), do: Instances.force_reset(i.key)
      for world <- @capitals, do: InstanceSupervisor.stop_instance(world, 1)
    end)

    # A capital holds thousands of units: on a busy machine its load outlasts the call the first
    # login makes into it, so both stand before anybody comes.
    for world <- @capitals do
      {:ok, pid} = InstanceSupervisor.get_or_start_instance(world, 1)
      :sys.get_state(pid, 300_000)
    end

    put_rows(%{
      "winterfest" => [
        row(51, 1976, 3245, 63, {3520, -1760, 3776, -1568}),
        row(51, 1970, 3242, 62, {3776, -1728, 4000, -1504}),
        row(22, 2293, 3244, 62, {-3552, -1088, -3392, -896})
      ]
    })

    :ok = LiveEvents.override("winterfest", :on)
  end

  defp row(world, socket, plug, flags, area),
    do: %{world_id: world, socket_id: socket, plug_id: plug, flags: flags, area: area}

  # Log in up to the last packet of the map entry; the client has not said it is loaded yet.
  defp login(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_command, :server_item_add])
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)
      |> TestClient.clear()

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_character_select, select)
  end

  # The plugs that came with the map entry, and those that came between it and a second and a half
  # after the client's ClientEnteredWorld.
  defp entry(client) do
    {client, with_entry} = map_entry(client)

    client =
      client
      |> TestClient.clear()
      |> TestClient.send_packet(:client_entered_world, <<0::little-16>>)

    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, inbox} = TestClient.collect(client, 1_500)
    {TestClient.clear(client), with_entry, plugs(inbox, guids(with_entry))}
  end

  # The plugs of the map entry on its way (one burst; ServerInstanceSettings is in the middle of it).
  defp map_entry(client) do
    {client, _} = TestClient.expect(client, :server_instance_settings, 120_000)
    {client, inbox} = TestClient.collect(client, 2_000)
    {client, plugs(inbox)}
  end

  defp seen(client, known) do
    {client, inbox} = TestClient.collect(client, 1_500)
    {TestClient.clear(client), plugs(inbox, known)}
  end

  defp ups(plugs), do: Enum.sort(for {:up, _guid, row} <- plugs, do: row)
  defp guids(plugs), do: Enum.sort(for {:up, guid, _row} <- plugs, do: guid)
  defp downs(plugs), do: Enum.sort(for {:down, guid} <- plugs, do: guid)

  test "login, off and on by command, the other capital, back, an instance, a relog; two players",
       %{
         port: port
       } do
    one = player("plug", 1, 1, 50, 167, at: @thayd)
    two = player("plug", 2, 1, 50, 167, at: @thayd)

    # A login: with the map entry, once.
    {a, with_entry, later} = port |> login(one) |> entry()
    assert ups(with_entry) == @thayd_rows
    assert later == []
    thayd = guids(with_entry)

    {b, with_entry, later} = port |> login(two) |> entry()
    assert {ups(with_entry), later} == {@thayd_rows, []}
    # The first player gets nothing more for the second's coming.
    assert {a, []} = seen(a, thayd)

    # The off switch, by one of them, for both; and on again.
    a = chat(a, "!holiday winterfest off")
    {a, gone} = seen(a, thayd)
    assert {ups(gone), downs(gone)} == {[], thayd}
    {b, gone} = seen(b, thayd)
    assert {ups(gone), downs(gone)} == {[], thayd}

    a = chat(a, "!holiday winterfest on")
    {a, back} = seen(a, thayd)
    assert ups(back) == @thayd_rows
    {b, back} = seen(b, thayd)
    assert ups(back) == @thayd_rows

    # Illium has its own, and none of Thayd's.
    {a, world} = a |> chat(@illium) |> change_world()
    assert world == 22
    {a, with_entry, later} = entry(a)
    assert {ups(with_entry), later} == {@illium_rows, []}

    # The event ends while the player loads its way back: the plugs its map entry sent go.
    {a, world} = a |> chat(@back) |> change_world()
    assert world == 51
    {a, with_entry} = map_entry(a)
    assert ups(with_entry) == @thayd_rows
    :ok = LiveEvents.override("winterfest", :off)
    a = a |> TestClient.clear() |> TestClient.send_packet(:client_entered_world, <<0::little-16>>)
    {a, _} = TestClient.expect(a, :server_player_entered_world, 120_000)
    {a, gone} = seen(a, thayd)
    assert {ups(gone), downs(gone)} == {[], thayd}

    # It begins again; the mall (an instance) has none; back in the city they are there again.
    :ok = LiveEvents.override("winterfest", :on)
    {a, back} = seen(a, thayd)
    assert ups(back) == @thayd_rows
    {a, world} = a |> chat("!house") |> change_world()
    assert world not in [22, 51]
    {a, with_entry, later} = entry(a)
    refute Enum.any?(ups(with_entry) ++ ups(later), &(&1 in @thayd_rows or &1 in @illium_rows))
    {a, world} = a |> chat(@back) |> change_world()
    assert world == 51
    {a, with_entry, later} = entry(a)
    assert {ups(with_entry), later} == {@thayd_rows, []}

    # A new login of the second player.
    TestClient.close(b)
    Process.sleep(1_000)
    {b, with_entry, later} = port |> login(two) |> entry()
    assert {ups(with_entry), later} == {@thayd_rows, []}

    TestClient.close(a)
    TestClient.close(b)
  end
end
