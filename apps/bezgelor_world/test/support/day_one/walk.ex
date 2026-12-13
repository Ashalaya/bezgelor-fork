defmodule BezgelorWorld.DayOne.Walk do
  @moduledoc """
  Drive the day-one bot through a loopback listener and record its walking
  packets for offline collision checks. Use in serial DataCase tests.
  """
  import ExUnit.Assertions
  import ExUnit.Callbacks, only: [on_exit: 1]
  import BezgelorDb.DataCase, only: [create_account: 1]

  alias BezgelorDb.{Accounts, Authorization}
  alias BezgelorProtocol.Packets.World.ClientEntityCommand
  alias BezgelorProtocol.TcpListener
  alias BezgelorWorld.DayOne.{Bot, Lanes, WalkTrace}
  alias BezgelorWorld.Zone.Instance
  alias BezgelorWorld.{SocialCase, TestClient, TestHelpers, WireRecording, WorldManager}

  @listener :e2e_day_one_walk_listener
  @interruptions [
    :server_change_world,
    :server_loading_screen,
    :server_movement_control,
    :server_movement_control_remove,
    :client_chat
  ]

  def setup_walk(env) do
    dir = System.fetch_env!(env)
    assert File.ls!(dir) == [], "#{env} must be an empty directory"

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

  def with_bot(port, world, fun) do
    bot = new_bot(port, world)

    try do
      WalkTrace.with_output(System.get_env("DAY_ONE_WALK_TRACE"), fn trace ->
        fun.(Bot.sweep_enter(%{bot | walk_trace: trace}))
      end)
    after
      Bot.sweep_close(bot)

      TestHelpers.wait_until(
        fn ->
          WorldManager.get_session(bot.account.id) == nil and
            TcpListener.connection_count(@listener) == 0
        end,
        10_000
      )

      SocialCase.settle()
    end
  end

  defp new_bot(port, world) do
    # Only the disposable account needs coordinate teleports for setup.
    ExUnit.CaptureIO.capture_io(fn -> Authorization.Sync.run() end)
    account = create_account("walk")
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
      worlds: [world],
      oracle: false
    })
    |> Bot.sweep_connect()
  end

  def place(bot, world, {x, y, z} = expected) do
    # sweep_teleport adds a metre of clearance above its target.
    bot = bot |> Bot.sweep_teleport(world, {x, y - 1.0, z}) |> Bot.sweep_settle()
    assert bot.world == world

    # A teleport can land in a private instance. Take its actual ID from the session.
    assert %{zone_id: ^world, instance_id: id} = WorldManager.get_session(bot.account.id)
    bot = %{bot | instance: id}
    assert_near(server_position(bot), expected)
    bot
  end

  @doc """
  Walk every leg in one recording, including any turnaround. Return the
  zone's starting position and the decoded SetPosition commands in order.
  Setup teleports, login and raw packets stay out of the exported files.
  """
  def record_walk(bot, legs) do
    zone = {bot.world, bot.instance}
    start = server_position(bot)
    assert_near(start, bot.position)
    {:ok, io} = StringIO.open("")

    try do
      recorder = %WireRecording{io: io, started_ms: System.monotonic_time(:millisecond)}
      bot = put_in(bot.client.recorder, recorder)

      bot =
        Enum.reduce(legs, bot, fn targets, bot ->
          bot =
            Enum.reduce(targets, bot, fn target, state -> Bot.sweep_move_to(state, target) end)

          {bot, _} = Bot.sweep_pump(bot, 500)
          assert {bot.world, bot.instance} == zone
          assert_near(server_position(bot), List.last(targets))
          bot
        end)

      events = TestClient.recorded_events(bot.client)
      refute Enum.any?(events, &(&1[:name] in @interruptions or &1[:closed] != nil))

      steps =
        for %{from: :client, name: :client_entity_command, payload: payload} <- events do
          assert {:ok, %{complete: true, commands: [{:set_position, point}]}} =
                   ClientEntityCommand.read(payload)

          point
        end

      assert length(steps) > 1
      assert_near(List.last(steps), List.last(List.last(legs)))
      assert_steps(start, steps, legs)
      {put_in(bot.client.recorder, nil), [start | steps]}
    after
      StringIO.close(io)
    end
  end

  defp assert_steps(start, steps, legs) do
    # Check the step budget and require every requested turn on the wire in order.
    left =
      Enum.reduce(steps, {start, List.flatten(legs)}, fn step, {prev, remaining} ->
        cost = BezgelorCore.MovementBudget.distance(prev, step)
        assert cost > 0 and cost <= 1.201
        [target | rest] = remaining

        hit =
          BezgelorCore.MovementBudget.distance(step, target) <= 0.001 and
            abs(elem(step, 1) - elem(target, 1)) <= 0.001

        {step, if(hit, do: rest, else: remaining)}
      end)

    assert {_, []} = left
  end

  defp server_position(%{world: world, instance: id} = bot) do
    assert %{zone_id: ^world, instance_id: ^id} = WorldManager.get_session(bot.account.id)
    {:ok, entity} = Instance.get_entity({world, id}, bot.guid)
    entity.position
  end

  def assert_near({x, y, z}, {tx, ty, tz}, tolerance \\ 0.001) do
    assert_in_delta x, tx, tolerance
    assert_in_delta y, ty, tolerance
    assert_in_delta z, tz, tolerance
  end
end
