defmodule BezgelorApi.PtrEntryGateTest do
  @moduledoc """
  The test world's entry gate on live (docs/design/test-world.md, "Who may enter"): a realm row
  with a required permission (Arboria's `testing.enter`) is listed for every account, but only an
  account holding that permission for that realm may select it on live's Change Realm and be
  admitted by live's `redeem`. A row without one behaves exactly as before.
  """
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  import Plug.Test
  import Plug.Conn
  import Ecto.Query, only: [from: 2]

  alias BezgelorApi.Handoff.Router
  alias BezgelorDb.{Accounts, Authorization, Realms, Repo}
  alias BezgelorDb.Authorization.{DefaultRoles, Registry, Rules, Sync}
  alias BezgelorDb.Schema.AdminAuditLog
  alias BezgelorProtocol.Handler.{RealmListHandler, RealmSelectHandler}
  alias BezgelorProtocol.{Handoff, PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerRealmList

  @secret String.duplicate("s3cret-", 6)
  @opts Router.init([])
  @ptr 2
  @ptr_name "Gate Test Arboria"

  setup do
    saved = Application.fetch_env(:bezgelor_protocol, :handoff)
    Application.put_env(:bezgelor_protocol, :handoff, secret: @secret, realms: [@ptr])

    on_exit(fn ->
      case saved do
        {:ok, value} -> Application.put_env(:bezgelor_protocol, :handoff, value)
        :error -> Application.delete_env(:bezgelor_protocol, :handoff)
      end
    end)

    start_supervised!(BezgelorApi.Handoff.Replay)
    ExUnit.CaptureIO.capture_io(fn -> Sync.run() end)

    live = ensure_live_realm()

    {:ok, ptr} =
      Realms.upsert_realm(@ptr, %{
        name: @ptr_name,
        address: "127.0.0.1",
        port: 24_001,
        type: :pve,
        online: true,
        required_permission: "testing.enter"
      })

    n = System.unique_integer([:positive])

    {:ok,
     ptr: ptr, live: live, ip: {10, rem(div(n, 65_536), 256), rem(div(n, 256), 256), rem(n, 256)}}
  end

  # This node's own realm row (live), online, without a requirement.
  defp ensure_live_realm do
    {:ok, live} =
      Realms.upsert_realm(BezgelorCore.Realm.id(), %{
        name: "Gate Test Live",
        address: "127.0.0.1",
        port: 24_000,
        type: :pve,
        online: true
      })

    live
  end

  defp tester(account, realm_id \\ @ptr) do
    role = Authorization.get_role_by_name("PTR Tester")
    {:ok, _} = Authorization.assign_role(account, role, nil, realm_id: realm_id)
    account
  end

  defp staff(account, role_name) do
    {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name(role_name))
    account
  end

  defp state(account), do: %{session_data: %{account_id: account && account.id}}

  # --- Live's Change Realm: the list ------------------------------------------------------------

  # The realm list live sends an account: {realm id => status}. The packet written from it carries
  # the same number of realms (the count after its unused uint64).
  defp realm_list(account) do
    {:reply_world_encrypted, :server_realm_list, data, _} =
      RealmListHandler.handle(<<>>, state(account))

    <<_unused::64, count::little-32, _::binary>> = data
    list = RealmListHandler.realm_list(account && account.id)
    assert count == length(list.realms)
    Map.new(list.realms, &{&1.realm_id, &1.status})
  end

  # The client's realm status (PreGameLib.CodeEnumRealmStatus): 4 Up, 3 Standby. The client has no
  # "locked" flag in its realm list, so a gated realm the account may not enter shows Standby.
  @up 4
  @locked 3

  describe "the realm row" do
    test "takes a declared permission key or nothing; a typo is refused", %{ptr: ptr} do
      assert ptr.required_permission == "testing.enter"
      assert {:error, cs} = Realms.update_realm(ptr, %{required_permission: "testing.entr"})
      assert {"is not a declared permission", _} = cs.errors[:required_permission]
      assert {:ok, open} = Realms.update_realm(ptr, %{required_permission: nil})
      assert open.required_permission == nil
    end

    test "a realm without a requirement admits everyone, as before", %{live: live} do
      assert live.required_permission == nil
      assert Realms.entry_allowed?(live, create_account("plain").id)
      assert Realms.entry_allowed?(live, nil)
    end
  end

  describe "the permission and the role" do
    test "testing.enter is a tester key, not staff, and the PTR Tester role holds only it" do
      perm = Registry.fetch!("testing.enter")
      assert perm.restricted == :tester
      assert perm.description =~ "Enter the test world"
      refute "testing.enter" in Registry.staff_keys()
      assert Rules.effective(Rules.builtin_rule("PTR Tester")) == ["testing.enter"]

      role = Authorization.get_role_by_name("PTR Tester")
      assert role.protected
      assert Enum.map(Authorization.get_role_permissions(role), & &1.key) == ["testing.enter"]
    end

    test "Super Admin holds it; no staff rule, Player or Tester grants it by accident" do
      assert "testing.enter" in Rules.effective(Rules.builtin_rule("Super Admin"))

      for name <- ["Admin", "Senior GM", "Game Master", "Moderator", "Player", "Tester"] do
        refute "testing.enter" in Rules.effective(Rules.builtin_rule(name)), name
      end
    end

    test "no default role on a production server may grant it" do
      assert DefaultRoles.privileged?(["testing.enter"])
    end
  end

  describe "live's realm list" do
    test "lists the gated realm for everyone, locked for an account without the permission",
         %{live: live} do
      list = realm_list(create_account("plain"))
      assert list[@ptr] == @locked
      assert list[live.id] == @up
    end

    test "shows it up for a PTR Tester (assigned for that realm) and Super Admin" do
      assert realm_list(tester(create_account("tester")))[@ptr] == @up
      assert realm_list(staff(create_account("owner"), "Super Admin"))[@ptr] == @up
    end

    test "a staff role alone does not unlock it" do
      assert realm_list(staff(create_account("gm"), "Admin"))[@ptr] == @locked
    end

    test "a PTR Tester assignment for another realm does not count" do
      assert realm_list(tester(create_account("elsewhere"), 3))[@ptr] == @locked
    end

    test "an offline gated realm is offline for everyone", %{ptr: ptr} do
      {:ok, _} = Realms.update_realm(ptr, %{online: false})
      offline = ServerRealmList.status(:offline)
      assert realm_list(create_account("plain"))[@ptr] == offline
      assert realm_list(tester(create_account("tester")))[@ptr] == offline
    end

    test "a realm without a requirement is listed up for everyone (unchanged)", %{ptr: ptr} do
      {:ok, _} = Realms.update_realm(ptr, %{required_permission: nil})
      assert realm_list(create_account("plain"))[@ptr] == @up
      assert realm_list(nil)[@ptr] == @up
    end
  end

  # --- Live's Change Realm: the select ----------------------------------------------------------

  defp select(account, realm_id) do
    payload =
      PacketWriter.new() |> PacketWriter.write_uint32(realm_id) |> PacketWriter.to_binary()

    RealmSelectHandler.handle(payload, state(account))
  end

  # The refusal reaches the player as a ServerRealmBroadcast at medium tier (centre-screen notice
  # and chat line), addressed to this session only: tier 1, then the wide string.
  defp refusal_text(payload) do
    r = PacketReader.new(payload)
    assert {:ok, 1, r} = PacketReader.read_bits(r, 2)
    assert {:ok, text, _} = PacketReader.read_wide_string(r)
    text
  end

  defp refusals(account) do
    Repo.all(
      from(l in AdminAuditLog,
        where: l.admin_account_id == ^account.id and l.action == "realm.entry_denied"
      )
    )
  end

  describe "live's realm select" do
    test "refuses the gated realm without the permission: no transfer, no new key, audited, and told" do
      account = create_account("plain")
      assert {:reply_world_encrypted, :server_realm_broadcast, payload, _} = select(account, @ptr)
      assert refusal_text(payload) == "#{@ptr_name} is open to testers only."
      assert Repo.reload!(account).session_key == nil

      assert [entry] = refusals(account)
      assert entry.target_type == "realm"
      assert entry.target_id == @ptr
      assert entry.details["permission"] == "testing.enter"
      assert entry.details["outcome"] == "denied"
      assert entry.details["door"] == "realm_select"

      # A player who keeps pressing writes one row a minute, counted.
      assert {:reply_world_encrypted, :server_realm_broadcast, _, _} = select(account, @ptr)
      assert [entry] = refusals(account)
      assert entry.details["count"] == 2
    end

    test "sends a PTR Tester and Super Admin to the realm with a fresh key" do
      for account <- [
            tester(create_account("tester")),
            staff(create_account("owner"), "Super Admin")
          ] do
        assert {:reply_world_encrypted, :server_new_realm, _, _} = select(account, @ptr)
        assert Repo.reload!(account).session_key != nil
        assert refusals(account) == []
      end
    end

    test "refuses a banned account before issuing a key (any realm)", %{ptr: ptr} do
      {:ok, _} = Realms.update_realm(ptr, %{required_permission: nil})
      account = create_account("banned")
      {:ok, _} = Accounts.create_suspension(account, "test", nil)
      assert {:ok, _state} = select(account, @ptr)
      assert Repo.reload!(account).session_key == nil
    end

    test "a realm without a requirement is selectable by everyone (unchanged)", %{ptr: ptr} do
      {:ok, _} = Realms.update_realm(ptr, %{required_permission: nil})
      account = create_account("plain")
      assert {:reply_world_encrypted, :server_new_realm, _, _} = select(account, @ptr)
      assert refusals(account) == []
    end
  end

  # --- Live's handoff: redeem and standing ------------------------------------------------------

  defp call(ctx, name, payload) do
    path = Handoff.path(name)
    body = Jason.encode!(payload)
    headers = Handoff.headers(@secret, @ptr, "POST", path, body, System.os_time(:second))

    conn =
      Enum.reduce(headers, conn("POST", path, body), fn {k, v}, c -> put_req_header(c, k, v) end)
      |> put_req_header("content-type", "application/json")
      |> Map.put(:remote_ip, ctx.ip)
      |> Router.call(@opts)

    {conn.status, Jason.decode!(conn.resp_body)}
  end

  # The key a live login (or live's Change Realm) leaves on the account; a modified client can
  # present it at the test world's port directly, which then redeems it here.
  defp redeem(ctx, account) do
    {:ok, raw} = Accounts.issue_session_key(account)
    key = Accounts.encode_session_key(raw)
    call(ctx, "redeem", %{email: account.email, session_key: key, account_id: account.id})
  end

  describe "redeem (the real gate: also a modified client connecting directly)" do
    test "403 not_permitted for an account without the permission; its key is spent; audited",
         ctx do
      account = create_account("plain")
      assert {403, %{"standing" => "not_permitted"} = body} = redeem(ctx, account)
      refute Map.has_key?(body, "account")
      refute Map.has_key?(body, "return_ticket")
      assert Repo.reload!(account).session_key == nil
      assert [%{details: %{"door" => "redeem"}}] = refusals(account)
    end

    test "200 for a PTR Tester and for Super Admin", ctx do
      assert {200, %{"standing" => "ok", "return_ticket" => _}} =
               redeem(ctx, tester(create_account("tester")))

      assert {200, %{"standing" => "ok"}} =
               redeem(ctx, staff(create_account("owner"), "Super Admin"))
    end

    test "403 for an Admin without the PTR Tester role", ctx do
      assert {403, %{"standing" => "not_permitted"}} =
               redeem(ctx, staff(create_account("gm"), "Admin"))
    end

    test "removing the role revokes at the next redeem", ctx do
      account = tester(create_account("tester"))
      assert {200, _} = redeem(ctx, account)
      {:ok, _} = Authorization.remove_role(account, Authorization.get_role_by_name("PTR Tester"))
      assert {403, %{"standing" => "not_permitted"}} = redeem(ctx, account)
    end

    test "a ban or a suspension still applies to a PTR Tester", ctx do
      banned = tester(create_account("banned"))
      {:ok, _} = Accounts.create_suspension(banned, "test", nil)
      assert {403, %{"standing" => "banned"}} = redeem(ctx, banned)

      suspended = tester(create_account("suspended"))
      {:ok, _} = Accounts.create_suspension(suspended, "test", 3)
      assert {403, %{"standing" => "suspended", "days" => _}} = redeem(ctx, suspended)
    end

    # Review 2, P2: the gate fails closed. A trusted test world whose row on live has no
    # requirement, or that has no row at all, admits nobody, and live says why in its log.
    test "without a requirement on the row, redeem admits nobody (fail closed) and logs it",
         ctx do
      {:ok, _} = Realms.update_realm(ctx.ptr, %{required_permission: nil})

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {403, %{"standing" => "not_permitted"}} = redeem(ctx, create_account("plain"))

          assert {403, %{"standing" => "not_permitted"}} =
                   redeem(ctx, tester(create_account("t")))
        end)

      assert log =~ "no entry gate"
    end

    test "without a realm row for the calling test world, redeem admits nobody", ctx do
      Repo.delete!(ctx.ptr)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {403, %{"standing" => "not_permitted"}} =
                   redeem(ctx, tester(create_account("t")))
        end)

      assert log =~ "no entry gate"
    end
  end

  describe "standing (the test world's sweep)" do
    test "says not_permitted for an account that lost the permission", ctx do
      kept = tester(create_account("kept"))
      lost = create_account("lost")
      banned = create_account("banned")
      {:ok, _} = Accounts.create_suspension(banned, "test", nil)

      assert {200, %{"standing" => standing}} =
               call(ctx, "standing", %{account_ids: [kept.id, lost.id, banned.id]})

      assert standing == %{
               "#{kept.id}" => "ok",
               "#{lost.id}" => "not_permitted",
               "#{banned.id}" => "banned"
             }
    end

    test "without a requirement on the row, standing says not_permitted (the sweep empties it)",
         ctx do
      {:ok, _} = Realms.update_realm(ctx.ptr, %{required_permission: nil})
      plain = create_account("plain")
      banned = create_account("banned")
      {:ok, _} = Accounts.create_suspension(banned, "test", nil)

      assert {200, %{"standing" => %{} = standing}} =
               call(ctx, "standing", %{account_ids: [plain.id, banned.id]})

      assert standing == %{"#{plain.id}" => "not_permitted", "#{banned.id}" => "banned"}
    end
  end
end
