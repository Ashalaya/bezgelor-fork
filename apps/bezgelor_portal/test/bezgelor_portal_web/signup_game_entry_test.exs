defmodule BezgelorPortalWeb.SignupGameEntryTest do
  @moduledoc """
  The whole new-player pipeline in one test (/goal: prove that an account
  created on the website can get into the game):

  1. the player signs up on the portal: `RegisterLive` (its rate limit,
     validation, `Accounts.register_account/2` with the SRP salt and verifier,
     and the verification email) through a LiveView test;
  2. the player clicks the link in the email: the token is read from the
     Swoosh test mailbox (delivery itself is the stubbed boundary) and the
     real `/verify/:token` route marks the email verified;
  3. the player launches the client: before the email is verified, STS
     refuses the login (error 3320, the client's "email address ... has not
     yet been verified" text); after, a real STS login (SRP6 over TCP, RC4)
     with the email and password typed into the signup form issues a game
     token;
  4. the client hands that token to the realm listener (ClientHelloAuth over
     TCP) and is told which world to join, with a fresh session key;
  5. the client joins the world listener with that session key, creates an
     Exile Human Warrior over the wire (ClientCharacterCreate), selects it and
     enters Northern Wilds (`BezgelorWorld.TestClient`, every packet checked
     by the real client's parser when installed).

  The password hashed at signup is the one the STS server verifies: signup
  and game login share the `BezgelorCrypto.Password` salt/verifier in
  `BezgelorDb.Schema.Account`, which is the point of the test. Email
  delivery is stubbed (Swoosh local adapter); the boundary is the mailbox,
  not the real SMTP hop.
  """

  use BezgelorPortalWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias BezgelorAuth.Test.StsClient
  alias BezgelorCrypto.PacketCrypt
  alias BezgelorDb.Accounts
  alias BezgelorProtocol.{ClientPackets, Framing, Opcode, PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient

  @password "hunter22hunter"
  @moduletag :database
  @moduletag timeout: 180_000

  # CharacterCreation: Exile Human Warrior, veteran start (Northern Wilds).
  @exile_human_warrior 3

  setup do
    # One sandbox owner for the whole run, shared with the listener connection
    # processes, and not timed out (the world entry can take a while).
    owner =
      Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo,
        shared: true,
        ownership_timeout: :infinity
      )

    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    # The realm the characters are created in (CharacterCreateHandler reads
    # :realm_id), as the world e2e tests do.
    realm = BezgelorDb.DataCase.ensure_realm()
    saved = Application.fetch_env(:bezgelor_realm, :realm_id)
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)
    on_exit(fn -> restore(:bezgelor_realm, :realm_id, saved) end)

    # One mailbox, one rate-limit window per run.
    Swoosh.Adapters.Local.Storage.Memory.delete_all()

    # The three listeners the client would find by config, on free ports:
    # STS (ranch), realm and world (TcpListener).
    {sts_ref, sts_port} = StsClient.start_listener()
    on_exit(fn -> :ranch.stop_listener(sts_ref) end)

    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :realm],
        name: :signup_realm_listener
      )

    on_exit(fn -> TcpListener.stop(:signup_realm_listener) end)

    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :signup_world_listener
      )

    on_exit(fn -> TcpListener.stop(:signup_world_listener) end)

    # The realm handler hands out this world's address from configuration.
    saved_port = Application.fetch_env(:bezgelor_world, :port)
    saved_address = Application.fetch_env(:bezgelor_world, :public_address)
    Application.put_env(:bezgelor_world, :port, TcpListener.get_port(:signup_world_listener))
    Application.put_env(:bezgelor_world, :public_address, "127.0.0.1")
    on_exit(fn -> restore(:bezgelor_world, :port, saved_port) end)
    on_exit(fn -> restore(:bezgelor_world, :public_address, saved_address) end)

    email = "signup#{System.unique_integer([:positive])}@test.com"

    {:ok,
     email: email, sts_port: sts_port, realm_port: TcpListener.get_port(:signup_realm_listener)}
  end

  # Signing in needs a verified email (owner decision 2026-11-29, against mass account
  # creation). Until the link in the verification email is clicked, the website refuses the
  # password and the game login (STS) refuses the account once the password proof is right, with error 3320,
  # which the client shows as "The email address associated with this NCSOFT account has
  # not yet been verified...". No game token is issued. (Before, bez-bss pinned the
  # opposite: nothing past the website looked at `email_verified_at`.)
  test "an account that never verified its email cannot sign in, on the website or in the game", ctx do
    {:ok, view, _html} = live(build_conn(), ~p"/register")

    params = %{
      "registration" => %{
        "email" => ctx.email,
        "password" => @password,
        "password_confirmation" => @password,
        "terms_accepted" => "true"
      }
    }

    _html = render_submit(view, "register", params)
    assert_redirect(view, "/login")

    # The verification mail is waiting (in development: at /dev/mailbox) and unused.
    assert [_] = Swoosh.Adapters.Local.Storage.Memory.all()
    account = Accounts.get_by_email(ctx.email)
    refute Accounts.email_verified?(account)

    # The website refuses the right password with the not-verified answer.
    assert {:error, :email_not_verified} = BezgelorPortal.Auth.authenticate(ctx.email, @password)

    # STS refuses the right password at KeyData and issues no game token.
    sts = StsClient.connect(ctx.sts_port)
    {sts, 403, body} = StsClient.srp_login(sts, ctx.email, @password)

    assert body =~ ~s(code="3320")
    {sts, 401, _} = StsClient.request(sts, "/Auth/RequestGameToken", "<Request></Request>\n")
    StsClient.close(sts)

    account = Accounts.get_by_email(ctx.email)
    assert account.game_token == nil
    refute Accounts.email_verified?(account)
  end

  test "an account created on the website gets into the game", ctx do
    # -- 1. signup on the portal ----------------------------------------------
    {:ok, view, _html} = live(build_conn(), ~p"/register")

    params = %{
      "registration" => %{
        "email" => ctx.email,
        "password" => @password,
        "password_confirmation" => @password,
        "terms_accepted" => "true"
      }
    }

    # (One change first: the browser sends phx-change before phx-submit.)
    html = render_change(view, "validate", params)
    refute html =~ "must be accepted"

    # The submit (phx-submit="register") creates the account and redirects.
    _html = render_submit(view, "register", params)

    # Registration succeeds and pushes to the login page (its flash is a
    # signed token; the account itself is asserted below).
    assert_redirect(view, "/login")

    # The account exists with the signup password's verifier, unverified.
    account = Accounts.get_by_email(ctx.email)
    assert account
    refute Accounts.email_verified?(account)
    assert account.salt
    assert account.verifier

    # Not verified yet: the game login is refused at KeyData (3320) with no token.
    sts = StsClient.connect(ctx.sts_port)
    {sts, 403, refused} = StsClient.srp_login(sts, ctx.email, @password)

    assert refused =~ ~s(code="3320")
    StsClient.close(sts)

    # -- 2. email verification (the link a real player clicks) ----------------
    # Boundary: delivery is stubbed (Swoosh local adapter); the token is read
    # from the test mailbox instead of an inbox.
    [email_sent] = Swoosh.Adapters.Local.Storage.Memory.all()
    assert email_sent.to == [{"", ctx.email}]

    # Phoenix tokens are base64url WITH dots (header.payload.signature), so the
    # capture must include them.
    [_, token] = Regex.run(~r{/verify/([A-Za-z0-9_.-]+)}, email_sent.text_body)
    conn = get(build_conn(), "/verify/#{token}")
    assert redirected_to(conn) == ~p"/login"

    account = Accounts.get_by_email(ctx.email)
    assert Accounts.email_verified?(account)

    # -- 3. game login: STS with the signup credentials ------------------------
    sts = StsClient.connect(ctx.sts_port)
    {sts, 200, _finish} = StsClient.srp_login(sts, ctx.email, @password)
    assert StsClient.request(sts, "/Auth/LoginFinish", "<Request></Request>\n") |> elem(1) == 200

    {_sts, 200, token_reply} =
      StsClient.request(sts, "/Auth/RequestGameToken", "<Request></Request>\n")

    StsClient.close(sts)

    [_, guid] = Regex.run(~r/<Token>([0-9a-f-]{36})<\/Token>/, token_reply)
    # The client sends the GUID's raw bytes; the server stores the raw hex.
    <<guid_bin::16-bytes, _::binary>> = guid |> String.split("-") |> guid_to_raw()

    # -- 4. the realm server: game token in, world address out ------------------
    {:ok, socket} = :gen_tcp.connect(~c"localhost", ctx.realm_port, [:binary, active: false])
    assert :server_hello = recv_plain(socket)
    auth = ClientPackets.client_hello_auth(email: ctx.email, game_token: guid_bin)

    :ok =
      :gen_tcp.send(
        socket,
        Framing.frame_packet(Opcode.to_integer(:client_hello_auth_realm), auth)
      )

    assert {:server_auth_accepted, _} = recv_encrypted(socket)
    assert {:server_realm_messages, _} = recv_encrypted(socket)
    assert {:server_realm_info, info} = recv_encrypted(socket)
    :ok = :gen_tcp.close(socket)

    # Where the client should go, and the session key for the world handshake.
    {:ok, _address, r0} = PacketReader.read_uint32(PacketReader.new(info))
    {:ok, world_port, r1} = PacketReader.read_uint16(r0)
    {:ok, session_key, r2} = PacketReader.read_bytes(r1, 16)
    {:ok, account_id, _} = PacketReader.read_uint32(r2)
    assert account_id == account.id
    assert world_port == TcpListener.get_port(:signup_world_listener)

    # -- 5. the world: character create, select, enter --------------------------
    client =
      world_port
      |> TestClient.connect()
      |> TestClient.hello_realm(account.id, session_key, ctx.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    {client, character_id} = create_character(client, "Signed#{@exile_human_warrior}")

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(character_id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)

    character = BezgelorDb.Characters.get_character(character_id)

    client =
      TestClient.send_packet(
        client,
        :client_entered_world,
        <<character.world_zone_id::little-16>>
      )

    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)

    # In the world: the zone's entities and the player's own state are flowing.
    {client, packets} = TestClient.collect(client, 2_000)
    ops = Enum.map(packets, &elem(&1, 0))
    assert :server_entity_create in ops
    assert :server_player_health_update in ops
    TestClient.close(client)
  end

  # ClientCharacterCreate: CharacterCreationId u32, Name wide string, Path 3 bits,
  # no customisation, no bones (the day-one bot's layout).
  defp create_character(client, name) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(creation_id())
      |> PacketWriter.write_wide_string(name)
      |> PacketWriter.write_bits(0, 3)
      |> PacketWriter.write_uint32_bits(0)
      |> PacketWriter.write_uint32_bits(0)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_create, payload)
    {client, reply} = TestClient.expect(client, :server_character_create)
    {:ok, id, _} = PacketReader.read_uint64(PacketReader.new(reply))
    {client, id}
  end

  defp creation_id do
    rows =
      BezgelorData.Store.list(:character_creations)
      |> Enum.filter(fn row ->
        g = &(Map.get(row, &1) || Map.get(row, String.to_atom(to_string(&1))))

        g.(:raceId) == 1 and g.(:classId) == 1 and g.(:factionId) == 167 and
          g.(:characterCreationStartEnum) == 3 and g.(:sex) == 0 and g.(:enabled) != false
      end)

    [row | _] = rows
    Map.get(row, :id) || Map.get(row, :ID)
  end

  # A GUID's raw bytes: the first three parts are little-endian, the rest as-is
  # (the STS server's own guid_to_raw_hex, mirrored on the client side).
  defp guid_to_raw([p1, p2, p3, p4, p5]) do
    reverse = fn hex ->
      hex |> String.graphemes() |> Enum.chunk_every(2) |> Enum.reverse() |> Enum.join()
    end

    (reverse.(p1) <> reverse.(p2) <> reverse.(p3) <> p4 <> p5) |> Base.decode16!(case: :mixed)
  end

  defp restore(app, key, saved) do
    case saved do
      {:ok, value} -> Application.put_env(app, key, value)
      :error -> Application.delete_env(app, key)
    end
  end

  defp recv_plain(socket) do
    {:ok, data} = :gen_tcp.recv(socket, 0, 5_000)
    <<_size::little-32, opcode::little-16, _payload::binary>> = data
    {:ok, name} = Opcode.from_integer(opcode)
    name
  end

  # Frames may arrive together; keep the remainder for the next call.
  defp recv_encrypted(socket) do
    case Process.get({:buffer, socket}, <<>>) do
      <<size::little-32, _::binary>> = buffer when byte_size(buffer) >= size ->
        <<frame::binary-size(size), rest::binary>> = buffer
        Process.put({:buffer, socket}, rest)
        decode_realm(frame)

      buffer ->
        {:ok, data} = :gen_tcp.recv(socket, 0, 5_000)
        Process.put({:buffer, socket}, buffer <> data)
        recv_encrypted(socket)
    end
  end

  defp decode_realm(<<_size::little-32, opcode::little-16, payload::binary>>) do
    assert {:ok, :server_auth_encrypted} = Opcode.from_integer(opcode)
    <<_len::little-32, encrypted::binary>> = payload
    crypt = PacketCrypt.new(PacketCrypt.key_from_auth_build())
    {:ok, <<inner::little-16, inner_payload::binary>>} = PacketCrypt.decrypt(crypt, encrypted)
    {:ok, name} = Opcode.from_integer(inner)
    {name, inner_payload}
  end
end
