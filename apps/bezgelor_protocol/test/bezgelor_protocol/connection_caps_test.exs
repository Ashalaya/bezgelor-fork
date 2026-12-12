defmodule BezgelorProtocol.ConnectionCapsTest do
  @moduledoc """
  What a listener and its connections allow: a set number of connections in all, a set number
  from one address at a time, a deadline to authenticate, and an idle timeout once nothing
  arrives (the client pings and sends its keep-alive while it is connected).
  """
  use ExUnit.Case
  @moduletag :no_client_data
  @moduletag :capture_log

  alias BezgelorProtocol.{Connection, ConnectionLimits, TcpListener}

  @listener :test_connection_caps

  setup do
    saved = Application.get_env(:bezgelor_protocol, :connection_limits)

    on_exit(fn ->
      if saved,
        do: Application.put_env(:bezgelor_protocol, :connection_limits, saved),
        else: Application.delete_env(:bezgelor_protocol, :connection_limits)
    end)

    :ok
  end

  describe "max_connections" do
    test "a listener allows the configured number of connections" do
      start_listener()

      assert :ranch.get_max_connections(@listener) ==
               ConnectionLimits.get(:game, :max_connections)
    end

    test "the number comes from config" do
      set_limits(max_connections: 7)
      start_listener()
      assert :ranch.get_max_connections(@listener) == 7
    end
  end

  describe "connections from one address" do
    test "one over the limit is closed before its greeting; a freed place is reused" do
      set_limits(max_per_ip: 2)
      port = start_listener()

      a = connect_greeted(port)
      _b = connect_greeted(port)

      {:ok, c} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
      assert {:error, :closed} = :gen_tcp.recv(c, 0, 2_000)

      :gen_tcp.close(a)
      # The place is given back when the connection process ends.
      wait_until(fn -> length(:ranch.procs(@listener, :connections)) == 1 end)
      _d = connect_greeted(port)
    end
  end

  describe "authentication deadline" do
    test "a connection that does not authenticate in time is closed" do
      set_limits(auth_deadline_ms: 200)
      socket = connect_greeted(start_listener())
      assert {:error, :closed} = :gen_tcp.recv(socket, 0, 2_000)
    end

    test "a connection that authenticated in time is kept" do
      set_limits(auth_deadline_ms: 200)
      socket = connect_greeted(start_listener())
      [pid] = :ranch.procs(@listener, :connections)

      ref = make_ref()

      send(
        pid,
        {:run, self(), ref,
         fn state ->
           {:ok, [], put_in(state.session_data[:account_id], 1)}
         end}
      )

      assert_receive {^ref, :ok}, 1_000
      assert {:error, :timeout} = :gen_tcp.recv(socket, 0, 600)
    end
  end

  describe "idle timeout" do
    test "a connection that sends nothing is closed" do
      set_limits(idle_timeout_ms: 300, auth_deadline_ms: 60_000)
      socket = connect_greeted(start_listener())
      assert {:error, :closed} = :gen_tcp.recv(socket, 0, 2_000)
    end

    test "a connection that keeps sending is kept, and closed once it stops" do
      set_limits(idle_timeout_ms: 300, auth_deadline_ms: 60_000)
      socket = connect_greeted(start_listener())

      # Pings every 100 ms for 900 ms: three times the timeout, each answered.
      for sequence <- 1..9 do
        :ok = :gen_tcp.send(socket, <<7, 0, 0, 0, 0, 0, sequence>>)
        assert {:ok, <<7, 0, 0, 0, 1, 0, ^sequence>>} = :gen_tcp.recv(socket, 7, 1_000)
        Process.sleep(100)
      end

      assert {:error, :closed} = :gen_tcp.recv(socket, 0, 2_000)
    end
  end

  defp set_limits(game),
    do: Application.put_env(:bezgelor_protocol, :connection_limits, game: game)

  defp start_listener do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        host: "127.0.0.1",
        handler: Connection,
        name: @listener,
        handler_opts: [connection_type: :auth]
      )

    on_exit(fn -> TcpListener.stop(@listener) end)
    TcpListener.get_port(@listener)
  end

  defp connect_greeted(port) do
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
    # The ServerHello.
    assert {:ok, <<_::binary>>} = :gen_tcp.recv(socket, 0, 2_000)
    socket
  end

  defp wait_until(fun, tries \\ 100) do
    cond do
      fun.() -> :ok
      tries == 0 -> flunk("condition not met in time")
      true -> Process.sleep(10) && wait_until(fun, tries - 1)
    end
  end
end
