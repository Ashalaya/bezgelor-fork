defmodule BezgelorPortalWeb.Admin.UserBanKickTest do
  @moduledoc """
  The admin ban disconnects the banned player (bez-7yg8): the page creates the
  suspension, and creating a suspension kicks the account's live sessions
  (BezgelorWorld.SuspensionKick).
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data
  @moduletag permissions: ["users.view", "users.ban"]

  alias BezgelorDb.Accounts
  alias BezgelorWorld.WorldManager

  defp account_online do
    email = "banned#{System.unique_integer([:positive])}@test.local"
    {:ok, account} = Accounts.create_account(email, "password")
    :ok = WorldManager.register_session(account.id, account.id, "Banned", self())
    on_exit(fn -> WorldManager.unregister_session(account.id) end)
    account
  end

  test "banning an online account from its admin page disconnects it", %{conn: conn} do
    account = account_online()
    {:ok, view, _html} = live(conn, ~p"/admin/users/#{account.id}")

    render_click(view, "show_ban_modal", %{})
    render_submit(view, "ban_account", %{"reason" => "Cheating", "permanent" => "on", "duration" => "7"})

    assert Accounts.get_active_suspension(account)
    assert_receive {:disconnect, "Your account has been banned"}
  end

  # The ban disconnects the banned account's website pages (BezgelorPortal.SessionEnd), never the
  # admin's who issued it.
  test "the ban ends the banned account's website pages and leaves the admin's", %{conn: conn, admin: admin} do
    account = account_online()
    BezgelorPortalWeb.Endpoint.subscribe(BezgelorPortal.Auth.live_socket_id(account.id))
    BezgelorPortalWeb.Endpoint.subscribe(BezgelorPortal.Auth.live_socket_id(admin.id))
    {:ok, view, _html} = live(conn, ~p"/admin/users/#{account.id}")

    render_click(view, "show_ban_modal", %{})
    render_submit(view, "ban_account", %{"reason" => "Cheating", "permanent" => "on", "duration" => "7"})

    banned_topic = BezgelorPortal.Auth.live_socket_id(account.id)
    assert_receive %Phoenix.Socket.Broadcast{topic: ^banned_topic, event: "disconnect"}
    admin_topic = BezgelorPortal.Auth.live_socket_id(admin.id)
    refute_received %Phoenix.Socket.Broadcast{topic: ^admin_topic}

    # The admin's page and session go on.
    assert render(view) =~ "Permanently Banned"
    assert {:ok, _view, _html} = live(conn, ~p"/admin/users/#{account.id}")
  end
end
