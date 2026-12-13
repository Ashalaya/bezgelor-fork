defmodule BezgelorRealm.Integration.RealmFlowTest do
  @moduledoc """
  The realm server's authentication handshake over a real socket, through the same
  connection type the realm listener uses (`:realm`):

  1. connect, receive ServerHello (plain)
  2. send ClientHelloAuth (plain; laid out as the client packs it)
  3. receive the answer inside ServerAuthEncrypted (opcode 0x0076): `uint32 length + 4`,
     then the build-key-encrypted `opcode uint16 | payload`

  The answer is ServerAuthDenied with a result code, or, for a good game token,
  ServerAuthAccepted + ServerRealmMessages + ServerRealmInfo.
  """

  use BezgelorDb.DataCase

  @moduletag no_client_data: :database

  alias BezgelorCrypto.PacketCrypt
  alias BezgelorDb.Accounts
  alias BezgelorProtocol.{ClientPackets, Framing, Opcode, TcpListener}

  setup_all do
    case BezgelorProtocol.PacketRegistry.start_link([]) do
      {:ok, _} -> :ok
      {:error, {:already_started, _}} -> :ok
    end

    name = :"test_realm_listener_#{System.unique_integer([:positive])}"

    {:ok, _} =
      TcpListener.start_link(
        # An ephemeral port, so parallel test runs on one machine never collide.
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :realm],
        name: name
      )

    on_exit(fn -> TcpListener.stop(name) end)

    {:ok, port: TcpListener.get_port(name)}
  end

  setup %{port: port} do
    {:ok, socket} = :gen_tcp.connect(~c"localhost", port, [:binary, active: false])
    on_exit(fn -> :gen_tcp.close(socket) end)

    {:ok, socket: socket, hello: recv_plain(socket)}
  end

  describe "authentication flow" do
    test "a connection receives ServerHello first", %{hello: hello} do
      assert {:ok, :server_hello} = hello
    end

    test "an unknown account is denied (invalid token)", %{socket: socket} do
      send_auth(socket, email: "nonexistent#{System.unique_integer([:positive])}@test.com")

      assert {:server_auth_denied, <<16::little-32, _error::little-32, _days::float-32-little>>} =
               recv_encrypted(socket)
    end

    test "a wrong client build is denied (version mismatch)", %{socket: socket} do
      send_auth(socket, build: 99_999)

      assert {:server_auth_denied, <<19::little-32, _::binary>>} = recv_encrypted(socket)
    end

    test "a banned account is denied", %{socket: socket} do
      {email, token} = account_with_token()
      account = Accounts.get_by_email(email)
      {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)

      # The ban ended the token from before it; the answer is still the ban, not an invalid token.
      assert Accounts.get_by_email(email).game_token == nil
      send_auth(socket, email: email, game_token: token)

      assert {:server_auth_denied, <<20::little-32, _::binary>>} = recv_encrypted(socket)
    end

    test "an account in good standing with a wrong token gets invalid token", %{socket: socket} do
      {email, _token} = account_with_token()
      send_auth(socket, email: email, game_token: :crypto.strong_rand_bytes(16))

      assert {:server_auth_denied, <<16::little-32, _::binary>>} = recv_encrypted(socket)
    end

    test "a valid game token is accepted and gets the realm info", %{socket: socket} do
      BezgelorDb.Repo.delete_all(BezgelorDb.Schema.Notice)
      {email, token} = account_with_token()
      send_auth(socket, email: email, game_token: token)

      assert {:server_auth_accepted, _} = recv_encrypted(socket)
      # No login notices: an empty realm message list.
      assert {:server_realm_messages, <<0::little-32>>} = recv_encrypted(socket)
      assert {:server_realm_info, info} = recv_encrypted(socket)
      assert byte_size(info) > 0
    end

    test "the realm messages are the titles of the published login notices", %{socket: socket} do
      alias BezgelorProtocol.Packets.Realm.ServerRealmMessages

      BezgelorDb.Repo.delete_all(BezgelorDb.Schema.Notice)
      {:ok, _} = BezgelorDb.Notices.create(%{title: "Found a bug? Type !bug in chat", status: "published", position: 1})
      {:ok, _} = BezgelorDb.Notices.create(%{title: "Not yet", status: "draft"})
      {:ok, _} = BezgelorDb.Notices.create(%{title: "Be excellent to each other", status: "published", position: 2})

      {email, token} = account_with_token()
      send_auth(socket, email: email, game_token: token)

      assert {:server_auth_accepted, _} = recv_encrypted(socket)
      assert {:server_realm_messages, payload} = recv_encrypted(socket)

      # One string per client language (Language.tbl IDs 1 to 5, zh-CN last): the client reads
      # its own language's string with no bounds check.
      expected = %ServerRealmMessages{
        messages: [
          %ServerRealmMessages.Message{
            index: 0,
            messages: List.duplicate("Found a bug? Type !bug in chat", 5)
          },
          %ServerRealmMessages.Message{
            index: 1,
            messages: List.duplicate("Be excellent to each other", 5)
          }
        ]
      }

      {:ok, w} = ServerRealmMessages.write(expected, BezgelorProtocol.PacketWriter.new())
      assert payload == BezgelorProtocol.PacketWriter.to_binary(w)
      assert {:server_realm_info, _} = recv_encrypted(socket)
    end

    test "a game token works once: presenting it again is denied (issue #105)", %{socket: socket, port: port} do
      {email, token} = account_with_token()

      send_auth(socket, email: email, game_token: token)
      assert {:server_auth_accepted, _} = recv_encrypted(socket)
      assert {:server_realm_messages, _} = recv_encrypted(socket)
      assert {:server_realm_info, _} = recv_encrypted(socket)

      {:ok, second} = :gen_tcp.connect(~c"localhost", port, [:binary, active: false])
      on_exit(fn -> :gen_tcp.close(second) end)
      assert {:ok, :server_hello} = recv_plain(second)
      send_auth(second, email: email, game_token: token)
      assert {:server_auth_denied, <<16::little-32, _::binary>>} = recv_encrypted(second)
    end

    test "an expired game token is denied (issue #105)", %{socket: socket} do
      {email, token} = account_with_token()
      account = Accounts.get_by_email(email)
      old = DateTime.add(DateTime.utc_now(), -(Accounts.game_token_ttl_seconds() + 5), :second)
      account |> Ecto.Changeset.change(game_token_issued_at: old) |> BezgelorDb.Repo.update!()

      send_auth(socket, email: email, game_token: token)
      assert {:server_auth_denied, <<16::little-32, _::binary>>} = recv_encrypted(socket)
      assert BezgelorDb.Repo.get!(BezgelorDb.Schema.Account, account.id).game_token == nil
    end

    test "a wrong game token is denied", %{socket: socket} do
      {email, _token} = account_with_token()
      send_auth(socket, email: email, game_token: :crypto.strong_rand_bytes(16))

      assert {:server_auth_denied, <<16::little-32, _::binary>>} = recv_encrypted(socket)
    end
  end

  # An account whose game token the client could present: the realm server looks the
  # token up as upper-case hex.
  defp account_with_token do
    account = create_account("auth")
    token = :crypto.strong_rand_bytes(16)
    {:ok, _} = Accounts.update_game_token(account, Base.encode16(token))
    {account.email, token}
  end

  defp send_auth(socket, opts) do
    payload = ClientPackets.client_hello_auth(opts)
    framed = Framing.frame_packet(Opcode.to_integer(:client_hello_auth), payload)
    :ok = :gen_tcp.send(socket, framed)
  end

  defp recv_plain(socket) do
    {:ok, data} = :gen_tcp.recv(socket, 0, 5000)
    <<_size::little-32, opcode::little-16, _payload::binary>> = data
    Opcode.from_integer(opcode)
  end

  # Frames may arrive together; keep what is left over for the next call.
  defp recv_encrypted(socket) do
    case Process.get({:buffer, socket}, <<>>) do
      <<size::little-32, _::binary>> = buffer when byte_size(buffer) >= size ->
        <<frame::binary-size(size), rest::binary>> = buffer
        Process.put({:buffer, socket}, rest)
        decode(frame)

      buffer ->
        {:ok, data} = :gen_tcp.recv(socket, 0, 5000)
        Process.put({:buffer, socket}, buffer <> data)
        recv_encrypted(socket)
    end
  end

  defp decode(<<_size::little-32, opcode::little-16, payload::binary>>) do
    assert {:ok, :server_auth_encrypted} = Opcode.from_integer(opcode)
    <<_len::little-32, encrypted::binary>> = payload
    crypt = PacketCrypt.new(PacketCrypt.key_from_auth_build())
    {:ok, <<inner::little-16, inner_payload::binary>>} = PacketCrypt.decrypt(crypt, encrypted)
    {:ok, name} = Opcode.from_integer(inner)
    {name, inner_payload}
  end
end
