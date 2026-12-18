defmodule BezgelorWorld.LatencyCommandTest do
  @moduledoc """
  `/c latency` (#2498): staff with `server.view_metrics` see one line per connection that has
  recorded round trips, by character name, worst p95 first; everyone else is refused.
  """
  use BezgelorDb.DataCase, async: false

  @moduletag no_client_data: :database

  alias BezgelorDb.Authorization
  alias BezgelorDb.Authorization.Sync
  alias BezgelorProtocol.{Latency, PacketReader}
  alias BezgelorProtocol.Latency.Table
  alias BezgelorWorld.Handler.ClientChatHandler

  setup do
    saved = Application.get_env(:bezgelor_world, :gm_commands_for_all)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, false)

    on_exit(fn ->
      if is_nil(saved),
        do: Application.delete_env(:bezgelor_world, :gm_commands_for_all),
        else: Application.put_env(:bezgelor_world, :gm_commands_for_all, saved)
    end)

    on_exit(fn -> Table.clear() end)

    # The built-in roles and their permissions, as the server seeds them at boot.
    ExUnit.CaptureIO.capture_io(fn -> Sync.run() end)
    :ok
  end

  defp staff_account do
    account = create_account("latencycommand")
    {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name("Admin"))
    account
  end

  # A row for a connection of its own: the table is keyed by the connection process, so each
  # row needs a pid no other row uses. The process stays idle and is stopped on exit.
  defp put_row(account, name, rtts) do
    pid = spawn(fn -> receive do: (:stop -> :ok) end)
    on_exit(fn -> send(pid, :stop) end)

    values = if is_integer(rtts), do: [rtts], else: Enum.to_list(rtts)
    latency = Enum.reduce(values, Latency.new(), &Latency.add(&2, &1))

    Table.put(pid, %{
      account_id: account.id,
      character_id: :erlang.phash2(name),
      character_name: name,
      latency: latency
    })

    pid
  end

  defp rows_of(packets) do
    for {:server_chat, payload} <- packets, do: text(payload)
  end

  # The text of a System-channel ServerChat, up to and including the wide string.
  defp text(payload) do
    {:ok, _channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
    {:ok, _chat_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _flags, r} = PacketReader.read_bits(r, 3)
    {:ok, _from_realm_id, r} = PacketReader.read_bits(r, 14)
    {:ok, _from_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _from_name, r} = PacketReader.read_wide_string(r)
    {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _r} = PacketReader.read_wide_string(r)
    text
  end

  defp session(account) do
    %{session_data: %{account_id: account.id, character_id: 4242, character_name: "Viewer"}}
  end

  test "a connection with samples has a line: name, counts and the three percentiles" do
    account = staff_account()
    put_row(account, "Pinchy", 1..100)

    {packets, _state} = ClientChatHandler.command("latency", session(account))

    assert rows_of(packets) == ["Pinchy: 100 samples, p50 50 ms, p95 95 ms, max 100 ms"]
  end

  test "the lines go worst p95 first" do
    account = staff_account()

    for {name, rtt} <- [{"Quick", 20}, {"Slow", 300}, {"Middle", 90}],
        do: put_row(account, name, rtt)

    {packets, _state} = ClientChatHandler.command("latency", session(account))

    assert rows_of(packets) == [
             "Slow: 1 samples, p50 300 ms, p95 300 ms, max 300 ms",
             "Middle: 1 samples, p50 90 ms, p95 90 ms, max 90 ms",
             "Quick: 1 samples, p50 20 ms, p95 20 ms, max 20 ms"
           ]
  end

  test "at most forty lines are listed, then how many are left" do
    account = staff_account()

    for n <- 1..45 do
      put_row(account, "Player#{String.pad_leading(to_string(n), 3, "0")}", n)
    end

    {packets, _state} = ClientChatHandler.command("latency", session(account))
    lines = rows_of(packets)

    assert length(lines) == 41
    assert List.last(lines) == "and 5 more"
    # 45 down to 6, worst first; the five fastest are the ones left out.
    assert hd(lines) =~ "Player045:"
    assert Enum.at(lines, 39) =~ "Player006:"
  end

  test "no samples is said plainly" do
    account = staff_account()

    {packets, _state} = ClientChatHandler.command("latency", session(account))

    assert rows_of(packets) == ["No samples yet."]
  end

  test "an account without the permission is refused" do
    account = create_account("latencycommand")
    put_row(account, "Pinchy", 40)

    {packets, _state} = ClientChatHandler.command("latency", session(account))

    assert [line] = rows_of(packets)
    assert line =~ "server.view_metrics"
    refute line =~ "Pinchy"
  end
end
