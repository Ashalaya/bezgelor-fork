defmodule BezgelorWorld.LatencyFlushTest do
  @moduledoc """
  A connection's round trips are written once when it leaves the world (#2498): one
  `connection_latency` row per character session, with the exact p50 and p95, the maximum and the
  player's network prefix, and the `[Latency]` log line. Nothing is written for a session the
  client never reported a round trip in.
  """
  use BezgelorDb.DataCase

  @moduletag no_client_data: :database

  import ExUnit.CaptureLog

  alias BezgelorDb.{ConnectionLatency, Repo}
  alias BezgelorProtocol.{Connection, Latency}

  setup do
    # The test config logs warnings only; the [Latency] line is info.
    level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: level) end)
    :ok
  end

  defp with_latency(account, character, rtts, ip) do
    latency = Enum.reduce(rtts, Latency.new(), &Latency.add(&2, &1))

    %Connection{
      connection_type: :world,
      session_data: %{
        account_id: account.id,
        character_id: character.id,
        character_name: character.name,
        client_ip: ip,
        latency: latency
      }
    }
  end

  test "leaving the world writes one row with the session's numbers" do
    account = create_account("latency")
    character = create_character!(account.id)
    state = with_latency(account, character, 1..100, {192, 168, 4, 9})

    log = capture_log([level: :info], fn -> Connection.leave_world(state) end)

    assert log =~ "[Latency] character #{character.id}"
    assert log =~ "100 samples"
    assert log =~ "p50 50 ms"
    assert log =~ "p95 95 ms"
    assert log =~ "max 100 ms"

    assert [row] = ConnectionLatency.recent(character_id: character.id)
    assert row.account_id == account.id
    assert row.character_id == character.id
    assert row.samples == 100
    assert row.p50 == 50
    assert row.p95 == 95
    assert row.max == 100
    assert row.ip_prefix == "192.168.4.0/24"
    assert %DateTime{} = row.started_at
    assert %DateTime{} = row.ended_at
    assert DateTime.compare(row.started_at, row.ended_at) in [:lt, :eq]
  end

  test "the session's samples are cleared, so the next character starts fresh" do
    account = create_account("latency")
    character = create_character!(account.id)
    state = with_latency(account, character, [20, 40], {10, 20, 30, 40})

    state = Connection.leave_world(state)

    assert state.session_data[:latency] == nil
    assert [row] = ConnectionLatency.recent(character_id: character.id)
    assert row.samples == 2 and row.p50 == 20 and row.p95 == 40 and row.max == 40
    assert row.ip_prefix == "10.20.30.0/24"
  end

  test "a session with no samples writes nothing and logs nothing" do
    account = create_account("latency")
    character = create_character!(account.id)

    state = %Connection{
      connection_type: :world,
      session_data: %{
        account_id: account.id,
        character_id: character.id,
        client_ip: {10, 0, 0, 1}
      }
    }

    log = capture_log([level: :info], fn -> Connection.leave_world(state) end)

    refute log =~ "[Latency]"
    assert ConnectionLatency.recent(character_id: character.id) == []
  end

  test "a write that fails is logged and does not crash the logout" do
    account = create_account("latency")
    character = create_character!(account.id)
    # No account row: the foreign key refuses the row.
    state = with_latency(%{account: account, id: 0}, character, [30], {192, 168, 4, 9})

    log = capture_log([level: :info], fn -> Connection.leave_world(state) end)

    # Logged as an error, and the logout went through: no row, and no raise.
    assert log =~ "[Latency] character #{character.id}"
    assert log =~ "storing character #{character.id}'s round trips failed"
    assert ConnectionLatency.recent(character_id: character.id) == []
  end

  test "the last samples are written when the connection ends" do
    account = create_account("latency")
    character = create_character!(account.id)
    state = with_latency(account, character, [45, 55], {172, 16, 0, 1})

    log = capture_log([level: :info], fn -> Connection.terminate(:disconnect, state) end)

    assert log =~ "[Latency] character #{character.id}"
    assert [row] = ConnectionLatency.recent(character_id: character.id)
    assert row.samples == 2 and row.p50 == 45 and row.p95 == 55 and row.max == 55
    assert row.ip_prefix == "172.16.0.0/24"
  end

  test "recent/1 lists the newest sessions first, per character when asked" do
    account = create_account("latency")
    character = create_character!(account.id)

    ExUnit.CaptureLog.capture_log(fn ->
      for rtt <- [10, 20, 30] do
        with_latency(account, character, [rtt], {127, 0, 0, 1}) |> Connection.leave_world()
      end
    end)

    assert [30, 20, 10] =
             ConnectionLatency.recent(character_id: character.id) |> Enum.map(& &1.p50)

    assert Enum.all?(ConnectionLatency.recent(), &(&1.character_id == character.id))
    assert Repo.aggregate(BezgelorDb.Schema.ConnectionLatency, :count) == 3
  end
end
