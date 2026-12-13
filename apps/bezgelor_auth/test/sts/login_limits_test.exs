defmodule BezgelorAuth.Sts.LoginLimitsTest do
  @moduledoc """
  Password guessing at the game login (STS) is limited. A refused password proof ends the SRP
  exchange: the next KeyData needs a new LoginStart (a new server key B), and the connection is
  closed after a few refusals. Refusals are counted per account and per client address, across
  connections, and over the limit the login is refused at LoginStart, before any SRP work, with
  the same 3002 reply as a wrong password. The lockout grows with each refusal and is capped.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorAuth.LoginThrottle
  alias BezgelorAuth.Test.StsClient
  alias BezgelorDb.Accounts

  @password "hunter22"
  @empty "<Request></Request>\n"

  setup do
    {ref, port} = StsClient.start_listener()
    on_exit(fn -> :ranch.stop_listener(ref) end)
    %{port: port, from: fresh_address()}
  end

  # A client address of this test's own, so per-address counts never meet another test's.
  defp fresh_address do
    n = System.unique_integer([:positive])
    {127, rem(div(n, 250), 250) + 1, rem(n, 250) + 2, 77}
  end

  defp account do
    email = "limits#{System.unique_integer([:positive])}@test.local"
    {:ok, _} = Accounts.create_account(email, @password)
    email
  end

  # One refused password proof on a connection of its own.
  defp fail_once(port, from, email) do
    c = StsClient.connect(port, from: from)
    {c, 401, body} = StsClient.srp_login(c, email, "wrong-password")
    assert body =~ ~s(code="3002")
    StsClient.close(c)
  end

  describe "on one connection" do
    test "a refused proof ends the exchange: KeyData again against the same B is refused", %{
      port: port,
      from: from
    } do
      email = account()
      c = StsClient.connect(port, from: from)
      {c, 200, salt, b} = StsClient.login_start(c, email)
      {c, 401, _} = StsClient.key_data(c, email, "wrong-password", salt, b)

      # The right password against the old B: refused, the client must start again.
      {c, status, _} = StsClient.key_data(c, email, @password, salt, b)
      assert status == 400

      # A new LoginStart works as before.
      {c, 200, _} = StsClient.srp_login(c, email, @password)
      {_c, 200, finish} = StsClient.request(c, "/Auth/LoginFinish", @empty)
      assert finish =~ "<AccessMask>1</AccessMask>"
    end

    test "the connection is closed after the third refused proof, which still gets its 3002 reply",
         %{port: port, from: from} do
      email = account()
      c = StsClient.connect(port, from: from)
      {c, 401, _} = StsClient.srp_login(c, email, "wrong-1")
      {c, 401, _} = StsClient.srp_login(c, email, "wrong-2")
      {c, 401, body} = StsClient.srp_login(c, email, "wrong-3")
      assert body =~ ~s(code="3002")
      assert StsClient.closed?(c)
    end
  end

  describe "per account" do
    test "after five refusals the account is refused at LoginStart, even with the right password",
         %{port: port, from: from} do
      email = account()
      for _ <- 1..5, do: fail_once(port, from, email)

      # From another address too: the count is the account's.
      c = StsClient.connect(port, from: fresh_address())
      {_c, 401, body} = StsClient.login_start(c, email)
      assert body =~ ~s(code="3002")
      refute body =~ "<KeyData>"
    end

    test "four refusals and then the right password logs in, and clears the account's count",
         %{port: port, from: from} do
      email = account()
      for _ <- 1..4, do: fail_once(port, from, email)
      c = StsClient.connect(port, from: from)
      {_c, 200, _} = StsClient.srp_login(c, email, @password)

      # Counting starts again from zero.
      for _ <- 1..4, do: fail_once(port, from, email)
      c = StsClient.connect(port, from: from)
      {_c, 200, _} = StsClient.srp_login(c, email, @password)
    end

    test "the letter case of the email does not reset the count", %{port: port, from: from} do
      email = account()
      for _ <- 1..5, do: fail_once(port, from, email)
      c = StsClient.connect(port, from: fresh_address())
      {_c, 401, _} = StsClient.login_start(c, String.upcase(email))
    end
  end

  describe "per client address" do
    test "after twenty refusals over several accounts, the address is refused for every account",
         %{port: port, from: from} do
      for _ <- 1..5 do
        email = account()
        for _ <- 1..4, do: fail_once(port, from, email)
      end

      email = account()
      c = StsClient.connect(port, from: from)
      {_c, 401, body} = StsClient.login_start(c, email)
      assert body =~ ~s(code="3002")

      # Another address logs the same account in.
      c = StsClient.connect(port, from: fresh_address())
      {_c, 200, _} = StsClient.srp_login(c, email, @password)
    end
  end

  describe "the lockout" do
    test "is none below the allowance, the base at it, then doubles and stops at the cap" do
      limits = [free: 5, base_ms: 60_000, max_ms: 900_000]
      assert LoginThrottle.lockout_ms(4, limits) == 0
      assert LoginThrottle.lockout_ms(5, limits) == 60_000
      assert LoginThrottle.lockout_ms(6, limits) == 120_000
      assert LoginThrottle.lockout_ms(8, limits) == 480_000
      assert LoginThrottle.lockout_ms(9, limits) == 900_000
      assert LoginThrottle.lockout_ms(1_000, limits) == 900_000
    end

    test "counts IPv6 clients per /64 network and IPv4 clients per address" do
      assert LoginThrottle.ip_key({203, 0, 113, 7}) == "203.0.113.7"
      assert LoginThrottle.ip_key({0x2001, 0xDB8, 1, 2, 3, 4, 5, 6}) == "2001:db8:1:2::/64"
      assert LoginThrottle.ip_key("2001:db8:1:2:ffff::1") == "2001:db8:1:2::/64"
      assert LoginThrottle.ip_key({0, 0, 0, 0, 0, 0xFFFF, 0xCB00, 0x7107}) == "203.0.113.7"
      assert LoginThrottle.ip_key(nil) == nil
    end
  end
end
