defmodule BezgelorProtocol.ConnectionFrameLimitsTest do
  @moduledoc """
  A frame whose size field describes no frame (below the 6-byte header) or a frame larger
  than any the client sends ends the connection, before authentication, on the realm and the
  world connection alike, as does data held for a frame beyond the buffer limit. Each
  connection process also has a heap ceiling, so a fault that grows it without end kills that
  connection and not the node.
  """
  use ExUnit.Case
  @moduletag :no_client_data
  @moduletag :capture_log

  alias BezgelorProtocol.{Connection, ConnectionLimits, TcpListener}

  for connection_type <- [:world, :auth] do
    describe "#{connection_type} connection" do
      setup do
        name = :"test_frame_limits_#{unquote(connection_type)}"

        {:ok, _} =
          TcpListener.start_link(
            port: 0,
            handler: Connection,
            name: name,
            handler_opts: [connection_type: unquote(connection_type)]
          )

        on_exit(fn -> TcpListener.stop(name) end)

        {:ok, socket} =
          :gen_tcp.connect(~c"localhost", TcpListener.get_port(name), [:binary, active: false])

        # The ServerHello comes first.
        {:ok, _hello} = :gen_tcp.recv(socket, 0, 5_000)
        [pid] = wait_for_connection(name)
        %{socket: socket, pid: pid}
      end

      test "a frame with a size of 0 closes the connection", %{socket: socket, pid: pid} do
        :ok = :gen_tcp.send(socket, <<0, 0, 0, 0, 0, 0>>)
        assert_closed_without_runaway(socket, pid)
      end

      test "a frame with a size of 3 closes the connection", %{socket: socket, pid: pid} do
        :ok = :gen_tcp.send(socket, <<3, 0, 0, 0, 0, 0, 1, 2, 3>>)
        assert_closed_without_runaway(socket, pid)
      end

      test "a frame larger than the client ever sends closes the connection on its header",
           %{socket: socket, pid: pid} do
        :ok = :gen_tcp.send(socket, <<0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00>>)
        assert_closed_without_runaway(socket, pid)
      end

      test "data held for a frame beyond the buffer limit closes the connection",
           %{socket: socket, pid: pid} do
        with_limits([max_buffer_bytes: 64], fn ->
          # A frame within the frame limit whose body runs past the buffer limit.
          :ok = :gen_tcp.send(socket, <<1_000::little-32, 3, 0>> <> :binary.copy(<<1>>, 100))
          assert_closed_without_runaway(socket, pid)
        end)
      end

      test "the connection process has a heap ceiling that kills it", %{pid: pid} do
        assert {:max_heap_size, %{size: size, kill: true}} = Process.info(pid, :max_heap_size)
        assert size > 0
        word = :erlang.system_info(:wordsize)
        assert size == div(ConnectionLimits.get(:game, :max_heap_bytes), word)
      end
    end
  end

  # Game connection limits for the duration of `fun` (this module is not async).
  defp with_limits(game, fun) do
    saved = Application.get_env(:bezgelor_protocol, :connection_limits)
    Application.put_env(:bezgelor_protocol, :connection_limits, game: game)

    try do
      fun.()
    after
      if saved,
        do: Application.put_env(:bezgelor_protocol, :connection_limits, saved),
        else: Application.delete_env(:bezgelor_protocol, :connection_limits)
    end
  end

  defp wait_for_connection(name, tries \\ 50) do
    case :ranch.procs(name, :connections) do
      [] when tries > 0 ->
        Process.sleep(10)
        wait_for_connection(name, tries - 1)

      pids ->
        pids
    end
  end

  # The server must close the socket within 2 s. The connection process is watched meanwhile:
  # if its memory runs away (the parser looping), it is killed at once and the test fails,
  # so a regression never takes the test machine's memory with it.
  defp assert_closed_without_runaway(socket, pid, deadline_ms \\ 2_000) do
    deadline = System.monotonic_time(:millisecond) + deadline_ms
    watch(socket, pid, deadline)
  end

  defp watch(socket, pid, deadline) do
    case Process.info(pid, :memory) do
      {:memory, bytes} when bytes > 64 * 1024 * 1024 ->
        Process.exit(pid, :kill)

        flunk(
          "the connection's memory ran away (#{div(bytes, 1024 * 1024)} MB) instead of closing"
        )

      _ ->
        case :gen_tcp.recv(socket, 0, 20) do
          {:error, :closed} ->
            :ok

          {:error, :timeout} ->
            if System.monotonic_time(:millisecond) > deadline do
              if Process.alive?(pid), do: Process.exit(pid, :kill)
              flunk("the connection was not closed within the deadline")
            else
              watch(socket, pid, deadline)
            end

          # Anything the server sends before closing (none expected) is skipped.
          {:ok, _data} ->
            watch(socket, pid, deadline)

          {:error, other} ->
            flunk("unexpected socket error: #{inspect(other)}")
        end
    end
  end
end
