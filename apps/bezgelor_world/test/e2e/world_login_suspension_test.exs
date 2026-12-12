defmodule BezgelorWorld.E2E.WorldLoginSuspensionTest do
  @moduledoc """
  The world server's sign-in (ClientHelloRealm) refuses a banned or suspended account even with a
  session key that is still valid: the suspension is read at the world too, not only at the login
  and realm servers. The suspensions here are written straight to the table, as one created on
  another node or before the key was issued would be, so the key is still stored.
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorDb.Schema.AccountSuspension
  alias BezgelorProtocol.TcpListener
  alias BezgelorWorld.TestClient

  @moduletag :database
  @moduletag timeout: 120_000

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    n = System.unique_integer([:positive])
    email = "worldban#{n}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Accounts.encode_session_key(key))
    listener = :"e2e_world_ban_listener_#{n}"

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

    {:ok, account: account, email: email, key: key, port: TcpListener.get_port(listener)}
  end

  defp suspend(account, start_time, end_time) do
    %AccountSuspension{}
    |> AccountSuspension.changeset(%{
      account_id: account.id,
      reason: "test",
      start_time: start_time,
      end_time: end_time
    })
    |> Repo.insert!()
  end

  defp days_from_now(days),
    do: DateTime.utc_now() |> DateTime.add(days * 86_400) |> DateTime.truncate(:second)

  defp sign_in(ctx) do
    ctx.port
    |> TestClient.connect()
    |> TestClient.hello_realm(ctx.account.id, ctx.key, ctx.email)
    |> TestClient.send_packet(:client_character_list, <<>>)
  end

  # A refused sign-in is answered as a wrong key is: no character list (the world auth handler does
  # not switch to the session key's encryption, so nothing the client sends next is understood).
  defp refused?(client) do
    {client, packets} = TestClient.collect(client, 3_000)
    TestClient.close(client)
    not Enum.any?(packets, fn {opcode, _} -> opcode == :server_character_list end)
  end

  test "a banned account is refused", ctx do
    suspend(ctx.account, days_from_now(0), nil)

    assert refused?(sign_in(ctx))
  end

  test "a suspended account is refused", ctx do
    suspend(ctx.account, days_from_now(0), days_from_now(1))

    assert refused?(sign_in(ctx))
  end

  test "an account whose suspension has ended gets its character list", ctx do
    suspend(ctx.account, days_from_now(-2), days_from_now(-1))

    {client, _list} = TestClient.expect(sign_in(ctx), :server_character_list)
    TestClient.close(client)
  end
end
