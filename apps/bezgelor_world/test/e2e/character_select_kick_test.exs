defmodule BezgelorWorld.E2E.CharacterSelectKickTest do
  @moduledoc """
  A game connection that is signed in but not in the world (at character select) is
  disconnected by a password reset, a change of address or a ban, as a player in the world is.
  Over TCP, with the client's own sign-in to the world (ClientHelloRealm).
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorProtocol.TcpListener
  alias BezgelorWorld.TestClient

  @moduletag :database
  @moduletag timeout: 240_000

  @password "password123"

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    n = System.unique_integer([:positive])
    {account, email, key} = signed_in("select#{n}@test.com")
    listener = :"e2e_select_kick_listener_#{n}"

    {:ok, _} =
      Supervisor.start_link(
        [
          TcpListener.child_spec(
            port: 0,
            handler: BezgelorProtocol.Connection,
            handler_opts: [connection_type: :world],
            name: listener
          )
        ],
        strategy: :one_for_one
      )

    port = TcpListener.get_port(listener)
    {:ok, account: account, email: email, key: key, port: port}
  end

  # An account as the realm server leaves it at login: its session key stored.
  defp signed_in(email) do
    {:ok, account} = Accounts.create_account(email, @password)
    key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Accounts.encode_session_key(key))
    {account, email, key}
  end

  defp at_character_select(port, account, key, email) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.hello_realm(account.id, key, email)
      |> TestClient.send_packet(:client_character_list, <<>>)

    {client, _list} = TestClient.expect(client, :server_character_list)
    client
  end

  # Whatever is still on the wire is read away; true once the server has closed.
  defp closed?(client, tries \\ 200) do
    case :gen_tcp.recv(client.socket, 0, 100) do
      {:error, :closed} -> true
      _ when tries > 0 -> closed?(client, tries - 1)
      _ -> false
    end
  end

  defp open?(client), do: not closed?(client, 10)

  test "a password reset closes it, and leaves another account's alone", ctx do
    client = at_character_select(ctx.port, ctx.account, ctx.key, ctx.email)
    {other, other_email, other_key} = signed_in("other" <> ctx.email)
    bystander = at_character_select(ctx.port, other, other_key, other_email)

    {:ok, _} = Accounts.reset_password(Accounts.get_by_id(ctx.account.id), "newpassword2")

    assert closed?(client)
    assert open?(bystander)
    TestClient.close(bystander)
  end

  test "a change of address closes it", ctx do
    client = at_character_select(ctx.port, ctx.account, ctx.key, ctx.email)

    {:ok, _} =
      Accounts.change_email(Accounts.get_by_id(ctx.account.id), "moved" <> ctx.email, @password)

    assert closed?(client)
  end

  test "a ban closes it", ctx do
    client = at_character_select(ctx.port, ctx.account, ctx.key, ctx.email)

    {:ok, _} = Accounts.create_suspension(ctx.account, "test", nil)

    assert closed?(client)
  end
end
