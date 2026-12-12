defmodule BezgelorApi.HandoffTest do
  @moduledoc """
  Live's handoff endpoints (`BezgelorApi.Handoff.Router`, docs/design/test-world.md): the
  signature, timestamp, caller and rate checks, each call's answers, the return ticket, and that
  nothing answers (and no listener starts) without the handoff settings.
  """
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  import Ecto.Query
  import Plug.Test
  import Plug.Conn

  alias BezgelorApi.Handoff.{Router, Ticket}
  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorProtocol.Handoff

  @secret String.duplicate("s3cret-", 6)
  @opts Router.init([])

  setup do
    saved = Application.fetch_env(:bezgelor_protocol, :handoff)
    Application.put_env(:bezgelor_protocol, :handoff, secret: @secret, realms: [2, 3])

    on_exit(fn ->
      case saved do
        {:ok, value} -> Application.put_env(:bezgelor_protocol, :handoff, value)
        :error -> Application.delete_env(:bezgelor_protocol, :handoff)
      end
    end)

    # The table of used signatures (started with the listener on a server).
    start_supervised!(BezgelorApi.Handoff.Replay)

    # The entry gate fails closed (review 2, P2): the test worlds' rows on live name the
    # permission, and the accounts these tests redeem hold it (`redeem/4`).
    ExUnit.CaptureIO.capture_io(fn -> BezgelorDb.Authorization.Sync.run() end)

    for id <- [2, 3] do
      {:ok, _} =
        BezgelorDb.Realms.upsert_realm(id, %{
          name: "Handoff Test World #{id}",
          address: "127.0.0.1",
          port: 24_000 + id,
          type: :pve,
          required_permission: "testing.enter"
        })
    end

    # Each test calls from its own address, so the rate limit of one does not reach another.
    n = System.unique_integer([:positive])
    {:ok, ip: {10, rem(div(n, 65_536), 256), rem(div(n, 256), 256), rem(n, 256)}}
  end

  # A signed call as the test world makes it; `opts` change one part to make it wrong.
  defp call(ctx, method, name, payload \\ nil, opts \\ []) do
    path = Handoff.path(name)
    body = if payload, do: Jason.encode!(payload), else: ""
    signed_body = Keyword.get(opts, :signed_body, body)
    ts = Keyword.get(opts, :ts, System.os_time(:second))

    headers =
      Handoff.headers(
        Keyword.get(opts, :secret, @secret),
        Keyword.get(opts, :realm, 2),
        method,
        path,
        signed_body,
        ts
      )

    headers = Keyword.get(opts, :headers, & &1).(headers)
    signed(ctx, method, path, body, headers)
  end

  defp signed(ctx, method, path, body, headers) do
    conn =
      Enum.reduce(headers, conn(method, path, body), fn {k, v}, c -> put_req_header(c, k, v) end)
      |> put_req_header("content-type", "application/json")
      |> Map.put(:remote_ip, ctx.ip)
      |> Router.call(@opts)

    {conn.status, Jason.decode!(conn.resp_body)}
  end

  defp with_key(account) do
    {:ok, raw} = Accounts.issue_session_key(account)
    Accounts.encode_session_key(raw)
  end

  # The PTR Tester role (every realm), once per account.
  defp permit(account) do
    role = BezgelorDb.Authorization.get_role_by_name("PTR Tester")
    _ = BezgelorDb.Authorization.assign_role(account, role)
    account
  end

  defp redeem(ctx, account, key, opts \\ []) do
    permit(account)

    payload = %{
      email: Keyword.get(opts, :email, account.email),
      session_key: key,
      account_id: Keyword.get(opts, :id, account.id)
    }

    call(ctx, "POST", "redeem", payload, Keyword.get(opts, :call, []))
  end

  describe "off by default" do
    test "without a secret nothing answers and no listener starts", ctx do
      Application.delete_env(:bezgelor_protocol, :handoff)
      refute Handoff.serving?()
      refute Handoff.client?()
      assert BezgelorApi.Application.handoff_children() == []
      assert {404, %{"error" => "not_found"}} = call(ctx, "GET", "hello")
      # Nor does the health report change.
      refute Map.has_key?(BezgelorApi.Health.report(), :handoff)
    end

    test "a secret shorter than 32 bytes, or no trusted realm, is off too", ctx do
      Application.put_env(:bezgelor_protocol, :handoff, secret: "short", realms: [2])
      refute Handoff.serving?()
      assert {404, _} = call(ctx, "GET", "hello", nil, secret: "short")

      Application.put_env(:bezgelor_protocol, :handoff, secret: @secret, realms: [])
      refute Handoff.serving?()
      assert BezgelorApi.Application.handoff_children() == []
    end

    test "with the settings the listener is a separate one, on loopback by default" do
      assert [BezgelorApi.Handoff.Replay, {Plug.Cowboy, opts}] =
               BezgelorApi.Application.handoff_children()

      assert opts[:plug] == Router
      assert opts[:options] == [ip: {127, 0, 0, 1}, port: 4003]
    end
  end

  describe "authentication" do
    test "hello answers a signed call with the versions and live's realm", ctx do
      assert {200, %{"versions" => [1], "realm" => realm}} = call(ctx, "GET", "hello")
      assert realm["id"] == BezgelorCore.Realm.id()
      assert is_binary(realm["address"]) and is_integer(realm["port"])
    end

    test "a wrong secret, a missing or stale timestamp, an untrusted realm or a changed body is 401",
         ctx do
      account = create_account("auth")
      key = with_key(account)
      now = System.os_time(:second)

      refused = %{"error" => "unauthorized"}
      assert {401, ^refused} = call(ctx, "GET", "hello", nil, secret: String.duplicate("x", 40))
      assert {401, ^refused} = call(ctx, "GET", "hello", nil, ts: now - 61)
      assert {401, ^refused} = call(ctx, "GET", "hello", nil, ts: now + 61)
      assert {401, ^refused} = call(ctx, "GET", "hello", nil, realm: 9)

      assert {401, ^refused} =
               call(ctx, "GET", "hello", nil, headers: &List.keydelete(&1, "x-handoff-sig", 0))

      assert {401, ^refused} =
               call(ctx, "GET", "hello", nil, headers: &List.keydelete(&1, "x-handoff-ts", 0))

      assert {401, ^refused} =
               call(ctx, "GET", "hello", nil, headers: &List.keydelete(&1, "x-handoff-realm", 0))

      # The body is signed: a signature over another account id does not redeem this one.
      payload = %{email: account.email, session_key: key, account_id: account.id}

      assert {401, ^refused} =
               call(ctx, "POST", "redeem", payload,
                 signed_body: Jason.encode!(%{payload | account_id: 1})
               )

      # The caller's realm is signed: a request signed by realm 3 cannot pass as realm 2's.
      swap = fn headers -> List.keyreplace(headers, "x-handoff-realm", 0, {"x-handoff-realm", "2"}) end
      assert {401, ^refused} = call(ctx, "POST", "redeem", payload, realm: 3, headers: swap)

      # None of these spent the key.
      assert Repo.reload!(account).session_key == key
    end

    test "the same signed POST works once (a captured request cannot be sent again)", ctx do
      account = permit(create_account("replay"))
      key = with_key(account)
      path = Handoff.path("redeem")
      body = Jason.encode!(%{email: account.email, session_key: key, account_id: account.id})
      headers = Handoff.headers(@secret, 2, "POST", path, body)

      assert {200, _} = signed(ctx, "POST", path, body, headers)
      assert {401, %{"error" => "unauthorized"}} = signed(ctx, "POST", path, body, headers)

      # Without the table of used signatures nothing is accepted.
      stop_supervised!(BezgelorApi.Handoff.Replay)
      headers = Handoff.headers(@secret, 2, "POST", Handoff.path("standing"), ~s({"account_ids":[1]}))
      assert {401, _} = signed(ctx, "POST", Handoff.path("standing"), ~s({"account_ids":[1]}), headers)
    end

    test "a flood from one address is turned away with 429", ctx do
      statuses = for _ <- 1..120, do: ctx |> call("GET", "hello") |> elem(0)
      assert 200 in statuses
      assert 429 in statuses
    end

    test "a body over 64 KB is refused", ctx do
      payload = %{account_ids: List.duplicate(1, 40_000)}
      assert {413, _} = call(ctx, "POST", "standing", payload)
    end
  end

  describe "redeem" do
    test "spends live's key once and answers the identity and a return ticket", ctx do
      account = create_account("redeem")
      key = with_key(account)

      assert {200, body} = redeem(ctx, account, key)

      assert body["account"] == %{
               "id" => account.id,
               "email" => account.email,
               "email_verified" => true
             }

      assert body["standing"] == "ok"
      assert :ok = Ticket.verify(body["return_ticket"], account.id, 2)

      # The key is spent: not again, and not on live's own world either.
      assert Repo.reload!(account).session_key == nil
      # (Another request: a second after now, so never the first one's signature; a second before now was
      # the first one's own when the clock had moved on between the two.)
      assert {404, _} = redeem(ctx, account, key, call: [ts: System.os_time(:second) + 1])

      assert {:error, :session_not_found} =
               Accounts.validate_session_key_with_account(account.email, key, account.id)
    end

    test "an expired key, another account's id or email, or a malformed key is refused alike",
         ctx do
      account = create_account("redeem")
      other = create_account("other")
      key = with_key(account)

      assert {404, %{"error" => "not_found"}} = redeem(ctx, account, key, id: other.id)
      assert {404, %{"error" => "not_found"}} = redeem(ctx, account, key, email: other.email)
      assert {400, _} = redeem(ctx, account, "not-a-key")
      assert {400, _} = call(ctx, "POST", "redeem", %{email: account.email})

      # The email's case does not matter (live lower-cases it), the key's age does.
      Repo.update_all(
        from(a in BezgelorDb.Schema.Account, where: a.id == ^account.id),
        set: [
          session_key_created_at:
            DateTime.utc_now() |> DateTime.add(-31 * 60) |> DateTime.truncate(:second)
        ]
      )

      assert {404, _} = redeem(ctx, account, key, email: String.upcase(account.email))
    end

    test "a banned, suspended or deleted account is refused, and its key is still spent", ctx do
      banned = create_account("banned")
      {:ok, _} = Accounts.create_suspension(banned, "test", nil)
      key = with_key(banned)
      assert {403, %{"standing" => "banned"}} = redeem(ctx, banned, key)
      assert Repo.reload!(banned).session_key == nil

      suspended = create_account("suspended")
      {:ok, _} = Accounts.create_suspension(suspended, "test", 3)

      assert {403, %{"standing" => "suspended", "days" => days}} =
               redeem(ctx, suspended, with_key(suspended))

      assert days > 2.9 and days <= 3.0

      deleted = create_account("deleted")
      key = with_key(deleted)
      {:ok, _} = Accounts.soft_delete_account(deleted)
      assert {410, %{"standing" => "deleted"}} = redeem(ctx, deleted, key)
    end
  end

  describe "return" do
    setup ctx do
      account = create_account("return")
      {200, %{"return_ticket" => ticket}} = redeem(ctx, account, with_key(account))
      {:ok, account: account, ticket: ticket}
    end

    test "a ticket from before a password reset buys nothing", ctx do
      {:ok, _} = Accounts.reset_password(Accounts.get_by_id(ctx.account.id), "newpassword2")

      assert {404, %{"error" => "bad_ticket"}} =
               call(ctx, "POST", "return", %{
                 account_id: ctx.account.id,
                 return_ticket: ctx.ticket
               })

      assert Repo.reload!(ctx.account).session_key == nil
    end

    test "the ticket buys a fresh live session key that live's world accepts", ctx do
      assert {200, %{"session_key" => key, "realm" => realm}} =
               call(ctx, "POST", "return", %{
                 account_id: ctx.account.id,
                 return_ticket: ctx.ticket
               })

      assert realm["id"] == BezgelorCore.Realm.id()

      assert {:ok, _} =
               Accounts.validate_session_key_with_account(ctx.account.email, key, ctx.account.id)
    end

    test "a ticket works only for its account, its realm and a day", ctx do
      other = create_account("other")
      now = System.os_time(:second)

      refused = {404, %{"error" => "bad_ticket"}}

      assert ^refused =
               call(ctx, "POST", "return", %{account_id: other.id, return_ticket: ctx.ticket})

      assert ^refused =
               call(
                 ctx,
                 "POST",
                 "return",
                 %{account_id: ctx.account.id, return_ticket: ctx.ticket}, realm: 3)

      expired = Ticket.mint(ctx.account.id, 2, now - Ticket.ttl_seconds() - 1)

      assert ^refused =
               call(ctx, "POST", "return", %{account_id: ctx.account.id, return_ticket: expired})

      # A test world cannot make its own: the key is live's.
      payload = <<1, ctx.account.id::32, 2::32, now::64>>

      forged =
        Base.url_encode64(payload <> :crypto.mac(:hmac, :sha256, @secret, payload),
          padding: false
        )

      assert ^refused =
               call(ctx, "POST", "return", %{account_id: ctx.account.id, return_ticket: forged})

      assert ^refused =
               call(ctx, "POST", "return", %{account_id: ctx.account.id, return_ticket: "garbage"})

      assert {400, _} = call(ctx, "POST", "return", %{account_id: ctx.account.id})
    end

    test "an account banned since it crossed cannot come back with a live key", ctx do
      {:ok, _} = Accounts.create_suspension(ctx.account, "test", nil)

      assert {403, %{"standing" => "banned"}} =
               call(ctx, "POST", "return", %{
                 account_id: ctx.account.id,
                 return_ticket: ctx.ticket
               })

      assert Repo.reload!(ctx.account).session_key == nil
    end
  end

  describe "standing" do
    test "reports each account's standing", ctx do
      ok = permit(create_account("ok"))
      banned = create_account("banned")
      {:ok, _} = Accounts.create_suspension(banned, "test", nil)
      suspended = create_account("suspended")
      {:ok, _} = Accounts.create_suspension(suspended, "test", 2)
      deleted = create_account("deleted")
      {:ok, _} = Accounts.soft_delete_account(deleted)
      unknown = deleted.id + 1_000_000

      assert {200, %{"standing" => standing}} =
               call(ctx, "POST", "standing", %{
                 account_ids: [ok.id, banned.id, suspended.id, deleted.id, unknown]
               })

      assert standing == %{
               "#{ok.id}" => "ok",
               "#{banned.id}" => "banned",
               "#{suspended.id}" => "suspended",
               "#{deleted.id}" => "deleted",
               "#{unknown}" => "unknown"
             }
    end

    test "at most 500 ids, all of them numbers", ctx do
      assert {400, _} = call(ctx, "POST", "standing", %{account_ids: Enum.to_list(1..501)})
      assert {400, _} = call(ctx, "POST", "standing", %{account_ids: ["1"]})
      assert {400, _} = call(ctx, "POST", "standing", %{})
    end
  end

  describe "the test world's client" do
    test "signs calls that live accepts (hello through the client)" do
      Application.put_env(:bezgelor_protocol, :handoff,
        secret: @secret,
        realms: [BezgelorCore.Realm.id()],
        url: "http://live.invalid",
        req_options: [plug: Router]
      )

      assert Handoff.client?()
      assert {:ok, 200, %{"versions" => [1]}} = BezgelorProtocol.Handoff.Client.hello()
    end

    test "says when live cannot be reached, within its timeout" do
      Application.put_env(:bezgelor_protocol, :handoff,
        secret: @secret,
        url: "http://127.0.0.1:1"
      )

      {micros, result} = :timer.tc(&BezgelorProtocol.Handoff.Client.hello/0)
      assert {:error, {:unreachable, _}} = result
      assert micros < 4_000_000

      # An address that never answers: the client gives up after its 3-second timeout.
      Application.put_env(:bezgelor_protocol, :handoff,
        secret: @secret,
        url: "http://10.255.255.1:9"
      )

      {micros, result} = :timer.tc(&BezgelorProtocol.Handoff.Client.hello/0)
      assert {:error, {:unreachable, _}} = result
      assert micros < 4_000_000
    end
  end
end
