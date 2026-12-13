defmodule BezgelorWorld.E2E.BotWalkSessionTest do
  @moduledoc """
  The day-one bot moves like a client (bez-xrl9): every move is a stepped walk at a legal speed, so the
  server's movement check (`BezgelorProtocol.MovementCheck`, bez-6kch) finds nothing, in `:log` mode and in
  `:reject` mode. A real character is created through the listener by the bot (`BezgelorWorld.DayOne.Bot`)
  and walks in a real world; the violations are counted from the check's telemetry event.

  A control: a single 40 m jump sent raw is a violation (so the count does show one), and in `:reject`
  mode the server puts the player back; the bot's next walk is accepted and ends where it was sent.
  """
  use ExUnit.Case, async: false
  import BezgelorDb.DataCase, only: [ensure_realm: 0]

  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorProtocol.TcpListener
  alias BezgelorWorld.DayOne.{Bot, Wire}
  alias BezgelorWorld.{SocialCase, TestHelpers}
  alias BezgelorWorld.Zone.Instance

  @moduletag :database
  @moduletag timeout: 300_000

  # Exile Human Warrior, veteran start.
  @class 1
  @faction 167
  @race 1

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_bot_walk_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_bot_walk_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_bot_walk_listener)}
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    saved_gm = Application.fetch_env(:bezgelor_world, :gm_commands_for_all)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    saved_trust = Application.fetch_env(:bezgelor_protocol, :trust_checks)

    realm = ensure_realm()
    saved_realm = Application.fetch_env(:bezgelor_realm, :realm_id)
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)

    # Count the movement violations of the test's one character.
    me = self()
    handler = "bot-walk-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:bezgelor, :trust, :movement_violation],
      fn _event, measurements, meta, _config -> send(me, {:violation, measurements, meta}) end,
      nil
    )

    on_exit(fn ->
      # Closing the client socket starts server-side position and played-time
      # saves. Keep this test's shared database owner until those have finished.
      TestHelpers.wait_until(
        fn -> TcpListener.connection_count(:e2e_bot_walk_listener) == 0 end,
        10_000
      )

      SocialCase.settle()
    end)

    on_exit(fn ->
      :telemetry.detach(handler)
      restore(:bezgelor_realm, :realm_id, saved_realm)
      restore(:bezgelor_protocol, :trust_checks, saved_trust)
      restore(:bezgelor_world, :gm_commands_for_all, saved_gm)
    end)

    :ok
  end

  defp restore(app, key, {:ok, v}), do: Application.put_env(app, key, v)
  defp restore(app, key, :error), do: Application.delete_env(app, key)

  defp trust(mode),
    do: Application.put_env(:bezgelor_protocol, :trust_checks, movement: [mode: mode])

  defp violations(acc \\ []) do
    receive do
      {:violation, m, _meta} -> violations([m | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp entered_bot(port) do
    email = "walk#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(key))

    config = %{
      port: port,
      account: account,
      email: email,
      session_key: key,
      creation_id: creation_id(),
      class: @class,
      class_name: "warrior",
      race: @race,
      race_name: "human",
      faction: @faction,
      faction_name: "Exile",
      start: 3,
      path: 0,
      mode: :strict,
      target_level: 15,
      time_budget_s: 600,
      worlds: [],
      oracle: false,
      name: "Wk" <> Integer.to_string(rem(System.unique_integer([:positive]), 10_000_000_000))
    }

    Bot.sweep_new(config) |> Bot.sweep_connect() |> Bot.sweep_enter()
  end

  defp creation_id do
    BezgelorData.Store.list(:character_creations)
    |> Enum.find_value(fn r ->
      g = &(Map.get(r, &1) || Map.get(r, String.to_atom(to_string(&1))))

      if g.(:classId) == @class and g.(:factionId) == @faction and g.(:raceId) == @race and
           g.(:characterCreationStartEnum) == 3 and g.(:sex) == 0 and g.(:enabled) != false,
         do: Map.get(r, :id) || Map.get(r, :ID)
    end)
  end

  defp server_position(s) do
    {:ok, entity} = Instance.get_entity({s.world, s.instance}, s.guid)
    entity.position
  end

  defp ahead({x, y, z}, d), do: {x + d, y, z}

  defp dist({a, _, c}, {x, _, z}), do: :math.sqrt((a - x) ** 2 + (c - z) ** 2)

  for mode <- [:log, :reject] do
    test "walks of any length are no violation in #{mode} mode", ctx do
      trust(unquote(mode))
      s = entered_bot(ctx.port)
      {s, _} = Bot.sweep_pump(s, 500)
      _ = violations()
      start = s.position

      # 36 m (more than the 30 m the check's budget holds), a turn on the spot, a short hop, then back.
      t0 = Bot.sweep_now_ms()
      s = Bot.sweep_move_to(s, ahead(start, 36.0))
      s = Bot.sweep_move_to(s, s.position, ahead(start, 100.0))
      s = Bot.sweep_move_to(s, ahead(start, 38.0), ahead(start, 100.0))
      s = Bot.sweep_move_to(s, start)
      {s, _} = Bot.sweep_pump(s, 500)
      walked_ms = Bot.sweep_now_ms() - t0

      assert violations() == []
      assert dist(server_position(s), start) < 0.5
      assert Map.get(s.report.counters, :move_corrections, 0) == 0
      # 74 m at the walking pace (9.6 m/s) is about 7.7 s: it was walked, not jumped.
      assert walked_ms > 6_500
      Bot.sweep_close(s)
    end
  end

  test "the control: one raw 40 m jump is a violation, and :reject puts the player back", ctx do
    trust(:reject)
    s = entered_bot(ctx.port)
    {s, _} = Bot.sweep_pump(s, 500)
    _ = violations()
    start = s.position

    s = Bot.sweep_send(s, :client_entity_command, Wire.move(1, ahead(start, 40.0)))
    {s, packets} = Bot.sweep_pump(s, 500)
    assert [%{distance: d}] = violations()
    assert d > 39.0
    assert Enum.any?(packets, &match?({:server_movement_control, _}, &1))
    assert dist(server_position(s), start) < 0.5

    # The walk that follows is accepted (the control was acknowledged) and ends where it was sent.
    target = ahead(start, 12.0)
    s = Bot.sweep_move_to(s, target)
    {s, _} = Bot.sweep_pump(s, 300)
    assert violations() == []
    assert dist(server_position(s), target) < 0.5
    Bot.sweep_close(s)
  end

  test "a correction in the middle of a walk: the bot reads where it is and goes on", ctx do
    trust(:reject)
    s = entered_bot(ctx.port)
    {s, _} = Bot.sweep_pump(s, 500)
    _ = violations()
    start = s.position

    # The jump is refused while the walk begins: the correction arrives during its first step.
    s = Bot.sweep_send(s, :client_entity_command, Wire.move(1, ahead(start, 40.0)))
    target = ahead(start, 12.0)
    s = Bot.sweep_move_to(s, target)
    {s, _} = Bot.sweep_pump(s, 300)

    assert [_the_jump] = violations()
    assert s.report.counters[:move_corrections] >= 1
    assert dist(server_position(s), target) < 0.5
    Bot.sweep_close(s)
  end

  test "a GM teleport is the server's move: the walk after it is no violation", ctx do
    trust(:reject)
    s = entered_bot(ctx.port)
    {s, _} = Bot.sweep_pump(s, 500)
    _ = violations()
    start = s.position

    s = Bot.sweep_teleport(s, s.world, ahead(start, 300.0))
    s = Bot.sweep_settle(s)
    s = Bot.sweep_move_to(s, s.position)
    s = Bot.sweep_move_to(s, ahead(start, 312.0))
    {s, _} = Bot.sweep_pump(s, 300)

    assert violations() == []
    assert dist(server_position(s), ahead(start, 312.0)) < 0.5
    Bot.sweep_close(s)
  end
end
