defmodule BezgelorProtocol.ConnectionForceKickTest do
  @moduledoc """
  A world connection the server ends on purpose (an administrator's kick, a sustained packet
  flood) first sends ServerForceKick (0x036A) with the reason, so the client shows why, and
  then closes.
  """
  use ExUnit.Case
  @moduletag :no_client_data
  @moduletag :capture_log

  alias BezgelorCrypto.PacketCrypt
  alias BezgelorProtocol.{Connection, Framing, Opcode, PacketRegistry, TcpListener}
  alias BezgelorProtocol.Packets.World.ServerForceKick

  # A client opcode no protocol handler uses.
  @test_opcode :client_housing_residence_privacy_level

  defmodule WhoAmI do
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(_payload, state) do
      send(
        :persistent_term.get({BezgelorProtocol.ConnectionForceKickTest, :test}),
        {:connection, self()}
      )

      {:ok, state}
    end
  end

  setup do
    :persistent_term.put({__MODULE__, :test}, self())

    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: Connection,
        name: :test_force_kick_listener,
        handler_opts: [connection_type: :world]
      )

    :ok = PacketRegistry.register(@test_opcode, WhoAmI)

    on_exit(fn ->
      PacketRegistry.unregister(@test_opcode)
      TcpListener.stop(:test_force_kick_listener)
    end)

    port = TcpListener.get_port(:test_force_kick_listener)
    {:ok, socket} = :gen_tcp.connect(~c"localhost", port, [:binary, active: false])
    crypt = PacketCrypt.new(PacketCrypt.key_from_auth_build())
    {[{:server_hello, _}], buffer} = recv_world(socket, crypt, <<>>, 1)

    :ok = :gen_tcp.send(socket, Framing.frame_packet(Opcode.to_integer(@test_opcode), <<>>))
    assert_receive {:connection, pid}, 5_000

    %{socket: socket, crypt: crypt, buffer: buffer, pid: pid}
  end

  test "an administrator's kick says so before the connection closes", ctx do
    send(ctx.pid, {:disconnect, "Kicked by administrator"})

    assert {[{:server_force_kick, payload}], rest} =
             recv_world(ctx.socket, ctx.crypt, ctx.buffer, 1)

    assert payload == <<ServerForceKick.reason(:logged_out_by_gm)>>
    assert rest == <<>>
    assert {:error, :closed} = :gen_tcp.recv(ctx.socket, 0, 5_000)
  end

  test "a packet flood is disconnected with a reason too", ctx do
    send(ctx.pid, {:disconnect, :packet_flood})

    assert {[{:server_force_kick, <<reason>>}], _} =
             recv_world(ctx.socket, ctx.crypt, ctx.buffer, 1)

    assert reason == ServerForceKick.reason(:account_disconnected)
    assert {:error, :closed} = :gen_tcp.recv(ctx.socket, 0, 5_000)
  end

  # Receive `count` server messages from inside ServerRealmEncrypted.
  defp recv_world(socket, crypt, buffer, count, acc \\ [])

  defp recv_world(_socket, _crypt, buffer, count, acc) when length(acc) >= count,
    do: {Enum.reverse(acc), buffer}

  defp recv_world(socket, crypt, buffer, count, acc) do
    {:ok, data} = :gen_tcp.recv(socket, 0, 5_000)
    {:ok, frames, rest} = Framing.parse_packets(buffer <> data)

    acc =
      Enum.reduce(frames, acc, fn {opcode, payload}, acc ->
        assert opcode == Opcode.to_integer(:server_realm_encrypted)
        <<_size::little-32, encrypted::binary>> = payload
        {:ok, <<inner::little-16, inner_payload::binary>>} = PacketCrypt.decrypt(crypt, encrypted)
        {:ok, name} = Opcode.from_integer(inner)
        [{name, inner_payload} | acc]
      end)

    recv_world(socket, crypt, rest, count, acc)
  end
end
