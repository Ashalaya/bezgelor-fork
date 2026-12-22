defmodule BezgelorApi.HandoffFloodTest do
  @moduledoc """
  Review 2, P1: junk logins on the test world's port must not each become a call to live, and a
  flood must not starve the ban and revocation sweep. The test world limits redeems per client
  address and in total before calling live; live keeps a separate budget per kind of call, so
  `standing` (the sweep) and `return` still answer while entries are turned away.
  """
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  import Plug.Test
  import Plug.Conn

  alias BezgelorApi.Handoff.Router
  alias BezgelorProtocol.Handoff
  alias BezgelorProtocol.Handoff.Entry

  @secret String.duplicate("s3cret-", 6)
  @opts Router.init([])

  setup do
    saved = Application.fetch_env(:bezgelor_protocol, :handoff)

    on_exit(fn ->
      case saved do
        {:ok, value} -> Application.put_env(:bezgelor_protocol, :handoff, value)
        :error -> Application.delete_env(:bezgelor_protocol, :handoff)
      end
    end)

    n = System.unique_integer([:positive])
    {:ok, n: n, ip: {10, rem(div(n, 65_536), 256), rem(div(n, 256), 256), rem(n, 256)}}
  end

  # A junk ClientHelloRealm as the world auth handler passes it on: any email, a random key.
  defp junk,
    do: %{email: "junk@x.invalid", session_key: :crypto.strong_rand_bytes(16), account_id: 7}

  # The test world, pointed at a live that refuses connections: a call to live fails fast as
  # :handoff_unavailable, a redeem stopped here is :handoff_rate_limited.
  defp test_world(limits) do
    Application.put_env(
      :bezgelor_protocol,
      :handoff,
      [secret: @secret, url: "http://127.0.0.1:1"] ++ limits
    )

    Entry.init_tickets()
    Entry.reset_limits()
  end

  describe "the test world limits redeems before calling live" do
    test "per client address", %{ip: ip, n: n} do
      test_world(entry_limit: {3, 60_000}, entry_global_limit: {1_000, 60_000})

      for _ <- 1..3, do: assert({:error, :handoff_unavailable} = Entry.redeem(junk(), ip))
      assert {:error, :handoff_rate_limited} = Entry.redeem(junk(), ip)

      # Another address still reaches live.
      other = {11, rem(n, 256), 0, 1}
      assert {:error, :handoff_unavailable} = Entry.redeem(junk(), other)
    end

    test "in total, whatever the number of addresses (stays under live's budget)", %{n: n} do
      test_world(entry_limit: {1_000, 60_000}, entry_global_limit: {5, 60_000})

      results = for i <- 1..8, do: Entry.redeem(junk(), {12, rem(n, 256), 1, i})
      assert Enum.count(results, &(&1 == {:error, :handoff_unavailable})) == 5
      assert Enum.count(results, &(&1 == {:error, :handoff_rate_limited})) == 3
    end

    test "the defaults stay well under live's 50 a second" do
      {per_ip, _} = Entry.limits()[:entry_limit]
      {global, window_ms} = Entry.limits()[:entry_global_limit]
      assert per_ip <= 10
      assert global * 1_000 / window_ms < 50
    end
  end

  # --- Live: one budget per kind of call -----------------------------------------------------

  defp live do
    Application.put_env(:bezgelor_protocol, :handoff, secret: @secret, realms: [2])
    start_supervised!(BezgelorApi.Handoff.Replay)
  end

  defp call(ip, method, name, payload) do
    path = Handoff.path(name)
    body = if payload, do: Jason.encode!(payload), else: ""
    headers = Handoff.headers(@secret, 2, method, path, body, System.os_time(:second))

    conn =
      Enum.reduce(headers, conn(method, path, body), fn {k, v}, c -> put_req_header(c, k, v) end)
      |> put_req_header("content-type", "application/json")
      |> Map.put(:remote_ip, ip)
      |> Router.call(@opts)

    conn.status
  end

  # `fun` with a fresh address and number, again until it ran within one second of the clock: live counts
  # per clock second (Hammer's windows), so a run across two of them has two budgets and says nothing about
  # one. A run within one second is the answer, whatever it is.
  defp within_a_second(fun, tries \\ 200)
  defp within_a_second(_fun, 0), do: flunk("never done within one second of the clock")

  defp within_a_second(fun, tries) do
    n = System.unique_integer([:positive])
    ip = {13, rem(div(n, 65_536), 256), rem(div(n, 256), 256), rem(n, 256)}
    second = System.system_time(:second)
    result = fun.(ip, n)
    if System.system_time(:second) == second, do: result, else: within_a_second(fun, tries - 1)
  end

  test "live: a flood of entries from the test world's address leaves the sweep and the way back their own budget" do
    live()
    account = create_account("swept")

    {entries, standing, return, entry} =
      within_a_second(fn ip, n ->
        {
          for(_ <- 1..60, do: call(ip, "GET", "hello", nil)),
          call(ip, "POST", "standing", %{account_ids: [account.id, n]}),
          call(ip, "POST", "return", %{account_id: account.id, return_ticket: "x#{n}"}),
          call(ip, "GET", "hello", nil)
        }
      end)

    # 50 a second, and not one more.
    assert entries == List.duplicate(200, 50) ++ List.duplicate(429, 10)
    # Asked while entries are still turned away.
    assert standing == 200
    refute return == 429
    assert entry == 429
  end
end
