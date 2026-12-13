defmodule BezgelorWorld.E2E.ExolabPrimeWalkTest do
  @moduledoc """
  The day-one bot walks the two short Exo-Lab Prime routes from tools/traversal.
  Check that the zone accepts both walks. The separate Windows geometry check
  should flag a collision with prop 4911 only on the center walk.

  From apps/bezgelor_world, set EXOLAB_WALK_DIR to an empty directory and run
  `mix test test/e2e/exolab_prime_walk_test.exs`. Replay center.json and west.json
  with `tools/traversal/check_walk.py --index <index> day-one <directory>`.
  Optionally set EXOLAB_CROSSING to an outbound crossing JSON file to walk to
  the pad and back too. Pass that file with --crossing during offline replay.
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
      {bot, west} = walk(bot, -30.0)

      walks = [{"center.json", center}, {"west.json", west}]

      extra =
        case System.get_env("EXOLAB_CROSSING") do
          nil -> []
          path -> [{"roundtrip.json", round_trip(bot, read_plan(path))}]
        end

      for {file, points} <- walks ++ extra do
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

  defp read_plan(path) do
    %{
      "world_id" => @world,
      "build" => 16042,
      "command" => "crossing",
      "status" => "clear",
      "route" => route,
      "waypoints" => points
    } = File.read!(path) |> JSON.decode!()

    assert route in ["west", "east"]

    points =
      Enum.map(points, fn [x, y, z] ->
        assert is_number(x) and is_number(y) and is_number(z)
        assert abs(x) <= 42 and y >= -154 and y <= -138 and z >= -304 and z <= 0
        {x, y, z}
      end)

    assert_near(hd(points), {0, -147.93, -304})
    assert_near(List.last(points), {0, -143.93, 0}, 0.01)
    x = if route == "west", do: -30, else: 30
    assert Enum.any?(points, fn {px, _, z} -> px == x and z >= -172 and z <= -95 end)
    assert Enum.all?(Enum.zip(points, tl(points)), fn {{_, _, z}, {_, _, next}} -> next > z end)
    points
  end

  defp place(bot, {x, y, z} = expected) do
    # sweep_teleport adds a metre of clearance above its target.
    bot = bot |> Bot.sweep_teleport(@world, {x, y - 1.0, z}) |> Bot.sweep_settle()
    assert bot.world == @world

    # The bot assumes instance 1 after a teleport. This lab is a private instance.
    assert %{zone_id: @world, instance_id: id} = WorldManager.get_session(bot.account.id)
    bot = %{bot | instance: id}
    assert_near(server_position(bot), expected)
    bot
  end

  defp walk(bot, x) do
    bot = place(bot, {x, @height, -168.0})
    start = server_position(bot)
    target = {x, @height, -160.0}
    {bot, steps} = record_walk(bot, [[target]])

    Enum.reduce(steps, -168.0, fn {px, py, z}, previous_z ->
      assert_in_delta px, x, 0.001
      assert_in_delta py, @height, 0.001
      # Day One's 1.2 m step, with room for float32 rounding.
      assert z > previous_z and z - previous_z <= 1.201
      z
    end)

    {bot, Enum.map([start | steps], &Tuple.to_list/1)}
  end

  defp round_trip(bot, points) do
    bot = place(bot, hd(points))
    start = server_position(bot)
    legs = [tl(points), tl(Enum.reverse(points))]
    {_bot, steps} = record_walk(bot, legs)

    # Each requested turn, including the pad, must occur on the wire in order.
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
    Enum.map([start | steps], &Tuple.to_list/1)
  end

  # One recorder spans every target, including the turnaround. Setup
  # teleports, login and raw packets stay out of the exported files.
  defp record_walk(bot, legs) do
    {:ok, io} = StringIO.open("")

    try do
      recorder = %WireRecording{io: io, started_ms: System.monotonic_time(:millisecond)}
      bot = put_in(bot.client.recorder, recorder)
      id = bot.instance

      bot =
        Enum.reduce(legs, bot, fn targets, bot ->
          bot =
            Enum.reduce(targets, bot, fn target, state -> Bot.sweep_move_to(state, target) end)

          {bot, _} = Bot.sweep_pump(bot, 500)
          assert %{zone_id: @world, instance_id: ^id} = WorldManager.get_session(bot.account.id)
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
      {put_in(bot.client.recorder, nil), steps}
    after
      StringIO.close(io)
    end
  end

  defp server_position(bot) do
    {:ok, entity} = Instance.get_entity({@world, bot.instance}, bot.guid)
    entity.position
  end

  defp assert_near({x, y, z}, {tx, ty, tz}, tolerance \\ 0.001) do
    assert_in_delta x, tx, tolerance
    assert_in_delta y, ty, tolerance
    assert_in_delta z, tz, tolerance
  end
end
