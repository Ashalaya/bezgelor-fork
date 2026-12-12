defmodule BezgelorWorld.E2E.ExolabPrimeWalkTest do
  @moduledoc """
  The day-one bot walks the two short Exo-Lab Prime routes from tools/traversal.
  Check that the zone accepts both walks. The separate Windows geometry check
  should flag a collision with prop 4911 only on the center walk.

  From apps/bezgelor_world, set EXOLAB_WALK_DIR to an empty directory and run
  `mix test test/e2e/exolab_prime_walk_test.exs`. Replay center.json and west.json
  with `tools/traversal/check_walk.py --index <index> day-one <directory>`.
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorDb.{Accounts, Authorization}
  alias BezgelorProtocol.Packets.World.ClientEntityCommand
  alias BezgelorProtocol.TcpListener
  alias BezgelorWorld.DayOne.{Bot, Lanes}
  alias BezgelorWorld.Zone.Instance
  alias BezgelorWorld.{TestClient, TestHelpers, WireRecording, WorldManager}

  @moduletag :exolab_walk
  @moduletag timeout: 600_000

  if System.get_env("EXOLAB_WALK_DIR") in [nil, ""] do
    @moduletag skip: "set EXOLAB_WALK_DIR to export both walks"
  end

  @listener :e2e_exolab_prime_walk_listener
  @world 2173
  @height -151.9
  @interruptions [
    :server_change_world,
    :server_loading_screen,
    :server_movement_control,
    :server_movement_control_remove,
    :client_chat
  ]

  setup do
    dir = System.fetch_env!("EXOLAB_WALK_DIR")
    assert File.ls!(dir) == [], "EXOLAB_WALK_DIR must be an empty directory"

    {:ok, _} =
      TcpListener.start_link(
        host: "127.0.0.1",
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: @listener
      )

    on_exit(fn -> TcpListener.stop(@listener) end)
    on_exit(fn -> TestHelpers.stop_all_instances() end)

    previous = Application.fetch_env(:bezgelor_protocol, :trust_checks)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_protocol, :trust_checks, value)
        :error -> Application.delete_env(:bezgelor_protocol, :trust_checks)
      end
    end)

    Application.put_env(:bezgelor_protocol, :trust_checks, movement: [mode: :reject])
    {:ok, port: TcpListener.get_port(@listener), dir: dir}
  end

  test "the zone accepts the center shortcut and the west control", %{port: port, dir: dir} do
    bot = new_bot(port)

    try do
      bot = Bot.sweep_enter(bot)
      {bot, center} = walk(bot, 0.0)
      {_bot, west} = walk(bot, -30.0)

      for {file, points} <- [{"center.json", center}, {"west.json", west}] do
        trace = %{world_id: @world, build: 16042, mode: "walk", positions: points}
        File.write!(Path.join(dir, file), JSON.encode!(trace) <> "\n", [:exclusive])
      end
    after
      Bot.sweep_close(bot)
      TestHelpers.wait_until(fn -> WorldManager.get_session(bot.account.id) == nil end, 10_000)
    end
  end

  defp new_bot(port) do
    # Only the disposable account needs coordinate teleports to set up each walk.
    ExUnit.CaptureIO.capture_io(fn -> Authorization.Sync.run() end)
    account = create_account("exolab")
    {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name("Game Master"))
    key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(key))

    # Exile Human Warrior, veteran start.
    rows = BezgelorData.Store.list(:character_creations)
    {:ok, {creation_id, 1}} = Lanes.pick_creation(rows, 1, 167, 3, 1)

    Bot.sweep_new(%{
      port: port,
      account: account,
      email: account.email,
      session_key: key,
      creation_id: creation_id,
      class: 1,
      class_name: "warrior",
      race: 1,
      race_name: "human",
      faction: 167,
      faction_name: "Exile",
      start: 3,
      path: 0,
      mode: :strict,
      target_level: 15,
      time_budget_s: 600,
      worlds: [@world],
      oracle: false
    })
    |> Bot.sweep_connect()
  end

  defp walk(bot, x) do
    # sweep_teleport adds a metre of clearance above its target.
    bot = bot |> Bot.sweep_teleport(@world, {x, @height - 1.0, -168.0}) |> Bot.sweep_settle()
    assert bot.world == @world

    # The bot assumes instance 1 after a teleport. This lab is a private instance.
    assert %{zone_id: @world, instance_id: id} = WorldManager.get_session(bot.account.id)
    bot = %{bot | instance: id}
    start = server_position(bot)
    assert_near(start, {x, @height, -168.0})

    target = {x, @height, -160.0}
    {bot, events} = record_walk(bot, target)
    refute Enum.any?(events, &(&1[:name] in @interruptions))
    assert %{zone_id: @world, instance_id: ^id} = WorldManager.get_session(bot.account.id)
    assert_near(server_position(bot), target)

    steps =
      for %{from: :client, name: :client_entity_command, payload: payload} <- events do
        assert {:ok, %{complete: true, commands: [{:set_position, point}]}} =
                 ClientEntityCommand.read(payload)

        point
      end

    assert length(steps) > 1
    assert_near(List.last(steps), target)

    Enum.reduce(steps, -168.0, fn {px, py, z}, previous_z ->
      assert_in_delta px, x, 0.001
      assert_in_delta py, @height, 0.001
      # Day One's 1.2 m step, with room for float32 rounding.
      assert z > previous_z and z - previous_z <= 1.201
      z
    end)

    {bot, Enum.map([start | steps], &Tuple.to_list/1)}
  end

  # Attach the TestClient recorder in memory only during the walk. Keep login,
  # character creation, both setup teleports and all raw packets out of the files.
  defp record_walk(bot, target) do
    {:ok, io} = StringIO.open("")

    try do
      recorder = %WireRecording{io: io, started_ms: System.monotonic_time(:millisecond)}
      bot = put_in(bot.client.recorder, recorder)
      {bot, _} = bot |> Bot.sweep_move_to(target) |> Bot.sweep_pump(500)
      {put_in(bot.client.recorder, nil), TestClient.recorded_events(bot.client)}
    after
      StringIO.close(io)
    end
  end

  defp server_position(bot) do
    {:ok, entity} = Instance.get_entity({@world, bot.instance}, bot.guid)
    entity.position
  end

  defp assert_near({x, y, z}, {tx, ty, tz}) do
    assert_in_delta x, tx, 0.001
    assert_in_delta y, ty, 0.001
    assert_in_delta z, tz, 0.001
  end
end
