defmodule BezgelorPortalWeb.NetworkRateLimitsTest do
  @moduledoc """
  The website's per-address limits count an IPv6 client by its /64 network: one household or host
  usually holds a whole /64, so counting each address was no limit at all. Sign-up also has a
  site-wide cap per hour, against mass account creation from many addresses.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import Phoenix.LiveViewTest

  alias BezgelorPortalWeb.ClientIp

  @loopback %{address: {127, 0, 0, 1}, port: 4000, ssl_cert: nil}
  @password "hunter22hunter"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    Hammer.delete_buckets("registration:all")
    on_exit(fn -> Hammer.delete_buckets("registration:all") end)
    :ok
  end

  defp conn_from(ip) do
    build_conn()
    |> Map.put(:remote_ip, {127, 0, 0, 1})
    |> Plug.Conn.put_req_header("x-forwarded-for", ip)
  end

  # A fresh /64 of the documentation prefix for each test, so the buckets never meet.
  defp network do
    n = System.unique_integer([:positive])

    "2001:db8:#{Integer.to_string(rem(div(n, 65_536), 65_536), 16)}:#{Integer.to_string(rem(n, 65_536), 16)}"
  end

  # An IPv4 visitor address of its own (in 100.64.0.0/10, which no other test uses).
  defp ipv4 do
    n = System.unique_integer([:positive])
    "100.#{64 + rem(div(n, 65_536), 64)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"
  end

  defp register_from(ip, params \\ %{}) do
    {:ok, view, _html} = live(conn_from(ip), "/register")

    render_submit(view, "register", %{
      "registration" =>
        Map.merge(
          %{
            "email" => "",
            "password" => "",
            "password_confirmation" => "",
            "terms_accepted" => "false"
          },
          params
        )
    })
  end

  describe "rate_limit_key/2" do
    test "an IPv6 client counts as its /64, an IPv4 client as its address" do
      assert ClientIp.rate_limit_key(@loopback, [{"x-forwarded-for", "2001:db8:1:2:aaaa::1"}]) ==
               "2001:db8:1:2::/64"

      assert ClientIp.rate_limit_key(@loopback, [{"x-forwarded-for", "2001:db8:1:2:bbbb::9"}]) ==
               "2001:db8:1:2::/64"

      assert ClientIp.rate_limit_key(@loopback, [{"x-forwarded-for", "203.0.113.7"}]) ==
               "203.0.113.7"

      assert ClientIp.rate_limit_key(@loopback, [{"x-forwarded-for", "::ffff:203.0.113.7"}]) ==
               "203.0.113.7"

      assert ClientIp.rate_limit_key(nil, nil) == "unknown"
    end

    test "the address itself is still there for anything that is not a rate limit" do
      assert ClientIp.from_connect_info(@loopback, [{"x-forwarded-for", "2001:db8::1"}]) ==
               "2001:db8::1"
    end
  end

  describe "per /64" do
    test "sign-up: two addresses of one /64 share the limit" do
      net = network()
      for _ <- 1..5, do: refute(register_from(net <> "::a") =~ "Too many registration attempts")
      assert register_from(net <> "::b") =~ "Too many registration attempts"
    end

    test "sign-in: two addresses of one /64 share the limit" do
      net = network()

      login = fn ip ->
        {:ok, view, _html} = live(conn_from(ip), "/login")
        email = "nobody#{System.unique_integer([:positive])}@example.invalid"
        render_submit(view, "login", %{"login" => %{"email" => email, "password" => "x"}})
      end

      for i <- 1..10, do: refute(login.(net <> "::#{i}") =~ "Too many sign-in attempts")
      assert login.(net <> "::ff") =~ "Too many sign-in attempts"
    end
  end

  describe "the site-wide sign-up cap" do
    setup do
      previous = Application.get_env(:bezgelor_portal, :rate_limits)
      Application.put_env(:bezgelor_portal, :rate_limits, signup_global: {2, 60_000 * 60})

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_portal, :rate_limits, previous),
          else: Application.delete_env(:bezgelor_portal, :rate_limits)
      end)
    end

    defp sign_up(ip) do
      email = "cap#{System.unique_integer([:positive])}@example.invalid"

      html =
        register_from(ip, %{
          "email" => email,
          "password" => @password,
          "password_confirmation" => @password,
          "terms_accepted" => "true"
        })

      {email, html}
    end

    test "over the cap a valid sign-up from a new address is refused and creates no account" do
      {first, _} = sign_up(ipv4())
      {second, _} = sign_up(ipv4())
      assert BezgelorDb.Accounts.get_by_email(first)
      assert BezgelorDb.Accounts.get_by_email(second)

      {third, html} = sign_up(ipv4())
      assert html =~ "Sign-up is very busy"
      refute BezgelorDb.Accounts.get_by_email(third)
    end

    test "attempts that create nothing do not use the cap up" do
      for _ <- 1..3, do: register_from(ipv4())
      {email, _html} = sign_up(ipv4())
      assert BezgelorDb.Accounts.get_by_email(email)
    end
  end
end
