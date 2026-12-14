defmodule BezgelorPortalWeb.SuspendedSessionTest do
  @moduledoc """
  A ban or suspension in force ends the account's website sessions, as it ends its game
  connections: the next page logs the browser out and the sign-in page says why, with the
  support address, and the account's open pages are disconnected at once (a broadcast on the
  account's live socket id). Closing the account disconnects its open pages too.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import Phoenix.LiveViewTest

  alias BezgelorDb.Accounts
  alias BezgelorPortal.Auth

  @password "oldpassword1"
  @help ~s(href="mailto:help@bezgelor.com")

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  defp account do
    {:ok, account} =
      Accounts.create_account(
        "ended#{System.unique_integer([:positive])}@example.invalid",
        @password
      )

    account
  end

  defp signed_in(account) do
    conn = post(build_conn(), "/auth/callback", %{"login_token" => Auth.login_token(account)})
    assert get_session(conn, :current_account_id) == account.id
    conn
  end

  # The next page after the ban, then the sign-in page it sends the browser to.
  defp next_page(conn) do
    res = get(recycle(conn), "/dashboard")
    assert redirected_to(res) == "/login"
    login = get(recycle(res), "/login")
    {res, login}
  end

  describe "the next page" do
    test "after a ban logs the browser out and the sign-in page says why" do
      account = account()
      conn = signed_in(account)
      {:ok, ban} = Accounts.create_suspension(account, "Cheating", nil)

      {res, login} = next_page(conn)
      assert get_session(res, :current_account_id) == nil
      html = html_response(login, 200)
      assert html =~ "This account has been permanently banned."
      assert html =~ "Questions? Email"
      assert html =~ @help

      # Logged out: the session stays ended once the ban is lifted.
      {:ok, _} = Accounts.remove_suspension(ban)
      assert redirected_to(get(recycle(login), "/dashboard")) == "/login"
    end

    test "after a timed suspension says so, with the time left" do
      account = account()
      conn = signed_in(account)
      {:ok, _} = Accounts.create_suspension(account, "Spam", 3)

      {_res, login} = next_page(conn)
      html = html_response(login, 200)
      assert html =~ "This account is suspended. Time remaining:"
      assert html =~ @help
    end

    test "the connected sign-in page keeps the message" do
      account = account()
      conn = signed_in(account)
      {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)

      res = get(recycle(conn), "/dashboard")
      {:ok, _view, html} = live(recycle(res), "/login")
      assert html =~ "This account has been permanently banned."
      assert html =~ @help
    end

    test "an open page's next event sends it to the sign-in page with the message" do
      account = account()
      conn = signed_in(account)
      {:ok, view, _} = live(recycle(conn), ~p"/settings")
      {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)

      result = render_click(view, "show_delete_modal", %{})
      {:ok, login} = follow_redirect(result, recycle(conn))
      html = html_response(login, 200)
      assert html =~ "This account has been permanently banned."
      assert html =~ @help
    end
  end

  describe "open pages" do
    test "a ban disconnects the account's open pages at once" do
      account = account()
      bystander = account()
      BezgelorPortalWeb.Endpoint.subscribe(Auth.live_socket_id(account.id))
      BezgelorPortalWeb.Endpoint.subscribe(Auth.live_socket_id(bystander.id))

      {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)

      assert_receive %Phoenix.Socket.Broadcast{topic: topic, event: "disconnect"}
      assert topic == Auth.live_socket_id(account.id)
      refute_received %Phoenix.Socket.Broadcast{event: "disconnect"}
    end

    test "a timed suspension disconnects them too" do
      account = account()
      BezgelorPortalWeb.Endpoint.subscribe(Auth.live_socket_id(account.id))
      {:ok, _} = Accounts.create_suspension(account, "Spam", 3)
      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
    end

    test "a suspension already over disconnects nothing" do
      account = account()
      BezgelorPortalWeb.Endpoint.subscribe(Auth.live_socket_id(account.id))
      {:ok, _} = Accounts.create_suspension(account, "Spam", 0)
      refute_received %Phoenix.Socket.Broadcast{event: "disconnect"}
    end

    test "closing the account disconnects them" do
      account = account()
      BezgelorPortalWeb.Endpoint.subscribe(Auth.live_socket_id(account.id))
      {:ok, _} = Accounts.soft_delete_account(account)
      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
    end
  end
end
