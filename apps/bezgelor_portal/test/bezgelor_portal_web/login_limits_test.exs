defmodule BezgelorPortalWeb.LoginLimitsTest do
  @moduledoc """
  Refused passwords at website sign-in are limited per client (`BezgelorPortal.RateLimiter.check_sign_in/2`),
  not per account: a guesser cannot lock the owner out, and the game login's per-account count
  (`BezgelorAuth.LoginThrottle`) does not reach the website (owner's decision, 2026-12-10).
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import Phoenix.LiveViewTest

  alias BezgelorDb.Accounts

  @password "hunter22hunter"
  @limited "Too many sign-in attempts"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  defp email(prefix), do: "#{prefix}#{System.unique_integer([:positive])}@example.invalid"

  defp account do
    {:ok, account} = Accounts.create_account(email("limits"), @password)
    account
  end

  # A visitor address of its own, through the local proxy (BezgelorPortalWeb.ClientIp).
  defp visitor_ip do
    n = System.unique_integer([:positive])
    "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"
  end

  defp login(email, password, ip \\ visitor_ip()) do
    conn =
      build_conn()
      |> Map.put(:remote_ip, {127, 0, 0, 1})
      |> Plug.Conn.put_req_header("x-forwarded-for", ip)

    {:ok, view, _html} = live(conn, ~p"/login")
    html = render_submit(view, "login", %{"login" => %{"email" => email, "password" => password}})
    {view, html}
  end

  # A sign-in that passed ends with the login token in the callback form (LoginLive).
  defp signed_in?(view), do: has_element?(view, ~s(#login-callback input[name="login_token"]))

  describe "per account" do
    test "after five wrong passwords from one address the owner still signs in from another" do
      a = account()
      guesser = visitor_ip()
      for _ <- 1..5, do: login(a.email, "wrong-password", guesser)

      {view, _html} = login(a.email, @password)
      assert signed_in?(view)
    end

    test "the answer for an unknown address is the same" do
      address = email("nobody")
      ip = visitor_ip()
      for _ <- 1..5, do: login(address, "wrong-password", ip)
      {_view, html} = login(address, "wrong-password", ip)
      assert html =~ @limited
    end

    test "refusals at the game login do not lock the website" do
      a = account()
      for _ <- 1..5, do: BezgelorAuth.LoginThrottle.failed(nil, a.email)
      {view, _html} = login(String.upcase(a.email), @password)
      assert signed_in?(view)
    end

    test "four wrong passwords and then the right one signs in" do
      a = account()
      for _ <- 1..4, do: login(a.email, "wrong-password")
      {view, _html} = login(a.email, @password)
      assert signed_in?(view)
    end
  end
end
