defmodule BezgelorPortalWeb.GrafanaAuthControllerTest do
  @moduledoc """
  Grafana in the admin area (docs/observability.md, "Grafana in the admin area"): Caddy asks
  `GET /admin/grafana-auth` with the visitor's cookie before each Grafana request, and passes the
  request on with the `X-Webauth-*` headers of a 200 answer. The answer follows the admin pages'
  rule (`BezgelorPortalWeb.AdminAccess`), the sign-in comes back to Grafana, the sidebar links to it
  when it is configured, and the session cookie is Secure over HTTPS.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag no_client_data: :database

  @moduletag permissions: ["server.view_metrics"]

  alias BezgelorDb.{Accounts, Repo, TwoFactor}
  alias BezgelorDb.Schema.Account
  alias BezgelorPortalWeb.{AdminAccess, AuthController, Endpoint, GrafanaAuthController}

  @webauth ~w(x-webauth-user x-webauth-email x-webauth-name x-webauth-role)

  defp signed_in(account),
    do: init_test_session(build_conn(), %{current_account_id: account.id})

  defp ask(conn, headers \\ []) do
    headers
    |> Enum.reduce(conn, fn {name, value}, conn -> put_req_header(conn, name, value) end)
    |> get("/admin/grafana-auth")
  end

  defp webauth(conn), do: for(h <- @webauth, v <- get_resp_header(conn, h), into: %{}, do: {h, v})

  defp no_totp(account) do
    {:ok, _} = TwoFactor.disable(account)
    Repo.get!(Account, account.id)
  end

  describe "an account that may see Grafana" do
    test "gets 200 with its login, email and the Viewer role", %{conn: conn, admin: admin} do
      conn = ask(conn)

      assert conn.status == 200
      assert get_resp_header(conn, "cache-control") == ["no-store"]

      assert webauth(conn) == %{
               "x-webauth-user" => "account-#{admin.id}",
               "x-webauth-email" => admin.email,
               "x-webauth-role" => "Viewer"
             }
    end

    @tag permissions: ["server.view_metrics", "server.manage_monitoring"]
    test "with server.manage_monitoring is a Grafana Admin", %{conn: conn} do
      conn = ask(conn)
      assert conn.status == 200
      assert get_resp_header(conn, "x-webauth-role") == ["Admin"]
    end

    test "cannot choose its own login or role by sending the headers", %{conn: conn, admin: admin} do
      conn =
        ask(conn, [
          {"x-webauth-user", "admin"},
          {"x-webauth-email", "someone@example.invalid"},
          {"x-webauth-role", "Admin"},
          {"x-webauth-name", "Someone"}
        ])

      assert conn.status == 200

      assert webauth(conn) == %{
               "x-webauth-user" => "account-#{admin.id}",
               "x-webauth-email" => admin.email,
               "x-webauth-role" => "Viewer"
             }
    end

    test "its login is the account id, which an email change leaves alone", %{admin: admin} do
      before = GrafanaAuthController.login(admin)

      {:ok, changed} =
        admin |> Ecto.Changeset.change(email: "new#{admin.id}@test.local") |> Repo.update()

      conn = ask(signed_in(changed))
      assert get_resp_header(conn, "x-webauth-user") == [before]
      assert get_resp_header(conn, "x-webauth-email") == [changed.email]
    end
  end

  describe "refused" do
    test "without two-factor authentication: 403, no headers", %{admin: admin} do
      conn = ask(signed_in(no_totp(admin)), [{"x-webauth-user", "admin"}])

      assert conn.status == 403
      assert webauth(conn) == %{}
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    @tag permissions: ["server.view_logs"]
    test "staff without server.view_metrics: 403, no headers", %{conn: conn} do
      conn = ask(conn)
      assert conn.status == 403
      assert webauth(conn) == %{}
    end

    @tag permissions: ["server.manage_monitoring"]
    test "server.manage_monitoring alone is not enough: 403", %{conn: conn} do
      assert ask(conn).status == 403
    end

    test "an account that is not staff: 403" do
      {:ok, player} =
        Accounts.create_account(
          "player#{System.unique_integer([:positive])}@test.local",
          "password"
        )

      conn = ask(signed_in(player))
      assert conn.status == 403
      assert webauth(conn) == %{}
    end

    test "a banned or suspended account: no headers, back to sign-in", %{admin: admin} do
      {:ok, _} = Accounts.create_suspension(admin, "test ban")
      conn = ask(signed_in(admin))

      assert conn.status == 302
      assert redirected_to(conn) == "/login"
      assert webauth(conn) == %{}
    end

    test "a closed account: no headers", %{admin: admin} do
      {:ok, _} = Accounts.soft_delete_account(admin)
      conn = ask(signed_in(admin))

      assert conn.status == 302
      assert webauth(conn) == %{}
    end
  end

  describe "no session" do
    test "goes to sign in and comes back to Grafana's start page" do
      conn = ask(build_conn(), [{"x-webauth-user", "account-1"}, {"x-webauth-role", "Admin"}])

      assert redirected_to(conn) == "/login"
      assert get_session(conn, :return_to) == "/admin/grafana/"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert webauth(conn) == %{}
    end

    test "comes back to the Grafana page it asked for" do
      uri = "/admin/grafana/d/abc/zones?orgId=1&from=now-6h"
      conn = ask(build_conn(), [{"x-forwarded-uri", uri}])
      assert get_session(conn, :return_to) == uri
    end

    test "never comes back to another site or another part of the portal" do
      for uri <- [
            "//evil.example/admin/grafana/",
            "https://evil.example/admin/grafana/",
            "/admin/grafana-evil",
            "/admin/users",
            "/admin/grafana/\\evil",
            "/admin/grafana/a b",
            "/admin/grafana/\r\nLocation: https://evil.example/"
          ] do
        conn = ask(build_conn(), [{"x-forwarded-uri", uri}])
        assert get_session(conn, :return_to) == "/admin/grafana/", inspect(uri)
      end
    end
  end

  describe "the sign-in's return path" do
    defp callback(session, account) do
      token = Phoenix.Token.sign(Endpoint, "login_token", {account.id, account.email})

      build_conn()
      |> init_test_session(session)
      |> post(~p"/auth/callback", %{"login_token" => token})
    end

    test "a sign-in goes back to the page that sent it", %{admin: admin} do
      conn = callback(%{return_to: "/admin/grafana/d/abc"}, admin)
      assert redirected_to(conn) == "/admin/grafana/d/abc"
      refute get_session(conn, :return_to)
    end

    test "a path that is not on this site is ignored", %{admin: admin} do
      for path <- ["//evil.example/", "https://evil.example/", "/\\evil.example", nil, 42] do
        conn = callback(%{return_to: path}, admin)
        assert redirected_to(conn) == ~p"/dashboard", inspect(path)
      end
    end

    test "local_path?/1 accepts only a path on this site" do
      assert AuthController.local_path?("/admin/grafana/")
      assert AuthController.local_path?("/admin/grafana/d/x?orgId=1&var-zone=All")

      for path <- [
            "",
            "admin",
            "//evil.example",
            "/\\evil",
            "/a\\b",
            "/a b",
            "/a\nb",
            "https://x/",
            nil
          ] do
        refute AuthController.local_path?(path), inspect(path)
      end
    end
  end

  describe "the shared rule" do
    # LiveDashboard mounts with on_mount({:require_permission, "server.view_metrics"}): whatever
    # the account, it opens exactly when Grafana's check answers 200.
    test "the LiveView hook and the Grafana check agree", %{admin: admin} do
      {:ok, player} =
        Accounts.create_account("p#{System.unique_integer([:positive])}@test.local", "password")

      ops = admin_account(["server.view_logs"])
      no_2fa = no_totp(admin_account(["server.view_metrics"]))
      banned = admin_account(["server.view_metrics"])
      {:ok, _} = Accounts.create_suspension(banned, "test ban")

      cases = [{admin, true}, {player, false}, {ops, false}, {no_2fa, false}, {banned, false}]

      for {account, allowed?} <- cases do
        grafana = ask(signed_in(account)).status == 200
        dashboard = get(signed_in(account), "/admin/dashboard/home").status == 200

        assert grafana == allowed?, "Grafana check for #{account.email}"
        assert dashboard == allowed?, "LiveDashboard for #{account.email}"
      end
    end

    test "both go through AdminAccess.check/2" do
      lib = Path.expand("../../../lib/bezgelor_portal_web", __DIR__)

      for file <- ["live/hooks.ex", "controllers/grafana_auth_controller.ex"] do
        assert File.read!(Path.join(lib, file)) =~ "AdminAccess.check(", file
      end
    end

    test "AdminAccess.check/2 gives the first reason", %{admin: admin} do
      assert AdminAccess.check(nil, "server.view_metrics") == {:error, :not_signed_in}
      assert AdminAccess.check(admin, "server.view_metrics") == :ok
      assert AdminAccess.check(admin) == :ok

      assert AdminAccess.check(admin, "server.manage_monitoring") ==
               {:error, {:missing_permission, "server.manage_monitoring"}}

      assert AdminAccess.check(no_totp(admin), "server.view_metrics") == {:error, :totp_required}
    end
  end

  describe "the sidebar link" do
    setup do
      previous = Application.get_env(:bezgelor_portal, :grafana_path)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_portal, :grafana_path, previous),
          else: Application.delete_env(:bezgelor_portal, :grafana_path)
      end)

      Application.delete_env(:bezgelor_portal, :grafana_path)
      :ok
    end

    test "is hidden while Grafana is not configured", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/admin")
      assert html =~ ~s(<a href="/admin/dashboard">LiveDashboard</a>)
      refute html =~ ">Grafana</a>"
    end

    test "is an ordinary link to GRAFANA_PATH when it is configured", %{conn: conn} do
      Application.put_env(:bezgelor_portal, :grafana_path, "/admin/grafana/")
      {:ok, _view, html} = live(conn, ~p"/admin")
      assert html =~ ~s(<a href="/admin/grafana/">Grafana</a>)
    end

    @tag permissions: ["server.view_logs"]
    test "is hidden from staff without server.view_metrics", %{conn: conn} do
      Application.put_env(:bezgelor_portal, :grafana_path, "/admin/grafana/")
      {:ok, _view, html} = live(conn, ~p"/admin")
      assert html =~ ~s(<a href="/admin/server">Server Operations</a>)
      refute html =~ ">Grafana</a>"
    end
  end

  describe "the session cookie" do
    setup do
      previous = Application.get_env(:bezgelor_portal, :session_cookie_secure)

      on_exit(fn ->
        if previous == nil,
          do: Application.delete_env(:bezgelor_portal, :session_cookie_secure),
          else: Application.put_env(:bezgelor_portal, :session_cookie_secure, previous)
      end)

      Application.delete_env(:bezgelor_portal, :session_cookie_secure)
      :ok
    end

    defp session_cookie(url) do
      conn = get(build_conn(:get, url), url)
      Map.fetch!(conn.resp_cookies, "_bezgelor_portal_key")
    end

    test "is Secure when the request came over HTTPS, and only then" do
      assert session_cookie("https://localhost/login")[:secure] == true
      refute session_cookie("http://localhost/login")[:secure]
    end

    test "SESSION_COOKIE_SECURE overrides it" do
      Application.put_env(:bezgelor_portal, :session_cookie_secure, true)
      assert session_cookie("http://localhost/login")[:secure] == true

      Application.put_env(:bezgelor_portal, :session_cookie_secure, false)
      refute session_cookie("https://localhost/login")[:secure]
    end

    test "secure_cookie?/1 follows the scheme" do
      assert Endpoint.secure_cookie?(%Plug.Conn{scheme: :https})
      refute Endpoint.secure_cookie?(%Plug.Conn{scheme: :http})
    end
  end
end
