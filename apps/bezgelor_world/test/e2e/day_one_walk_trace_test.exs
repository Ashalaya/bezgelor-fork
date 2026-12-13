defmodule BezgelorWorld.E2E.DayOneWalkTraceTest do
  use ExUnit.Case, async: true

  alias BezgelorProtocol.CreatureMovement
  alias BezgelorWorld.DayOne.{WalkTrace, Wire}

  @moduletag :no_client_data
  @moduletag :tmp_dir

  defp rows(path), do: path |> File.stream!() |> Enum.map(&JSON.decode!/1)

  test "positions match the wire and a turn or teleport never connects two legs", ctx do
    path = Path.join(ctx.tmp_dir, "walk.jsonl")
    start = {1.1, 2.0, 3.0}
    target = {2.1, 2.0, 3.0}

    WalkTrace.with_output(path, fn trace ->
      trace
      |> WalkTrace.start({2173, 42}, start)
      |> WalkTrace.sent(Wire.move(1, {1.5, 2.0, 3.0}))
      |> WalkTrace.sent(Wire.move(2, target, 1.0))
      |> WalkTrace.finish()
      |> WalkTrace.start({2173, 42}, target)
      |> WalkTrace.sent(Wire.move(3, target, -1.0))
      |> WalkTrace.finish()
      |> WalkTrace.observe([{:server_loading_screen, <<>>}], 1)
      |> WalkTrace.start({51, 7}, {50.0, -10.0, 1.0})
      |> WalkTrace.sent(Wire.move(4, {51.0, -10.0, 1.0}))
      |> WalkTrace.finish()
    end)

    <<a::float-32, b::float-32>> = <<1.1::float-32, 2.1::float-32>>

    assert rows(path) == [
             %{
               "world_id" => 2173,
               "instance_id" => 42,
               "build" => 16042,
               "mode" => "walk",
               "positions" => [[a, 2.0, 3.0], [1.5, 2.0, 3.0], [b, 2.0, 3.0]]
             },
             %{
               "world_id" => 51,
               "instance_id" => 7,
               "build" => 16042,
               "mode" => "walk",
               "positions" => [[50.0, -10.0, 1.0], [51.0, -10.0, 1.0]]
             }
           ]

    assert_raise File.Error, fn -> WalkTrace.with_output(path, fn _ -> :ok end) end
    assert length(rows(path)) == 2
  end

  test "missing steps, interrupted legs and partial decodes cannot pass as walks", ctx do
    path = Path.join(ctx.tmp_dir, "interrupted.jsonl")
    origin = {1.0, 0.0, 0.0}
    step = Wire.move(1, {2.0, 0.0, 0.0})
    truncated = binary_part(step, 0, byte_size(step) - 1)

    WalkTrace.with_output(path, fn trace ->
      trace
      |> WalkTrace.start({51, 4}, origin)
      |> WalkTrace.observe([{:server_movement_control, <<>>}], 1)
      |> WalkTrace.sent(step)
      |> WalkTrace.finish()
      |> WalkTrace.start({51, 4}, origin)
      |> WalkTrace.sent(step)
      |> WalkTrace.observe([{:server_change_world, <<>>}], 1)
      |> WalkTrace.finish()
      |> WalkTrace.start({51, 4}, origin)
      |> WalkTrace.sent(truncated)
      |> WalkTrace.finish()
      |> WalkTrace.start({51, 4}, origin)
      |> WalkTrace.finish(:time_budget)
      |> WalkTrace.start({51, 4}, origin)
      |> WalkTrace.finish()
    end)

    expected =
      ~w(server_movement_control server_change_world invalid_movement time_budget missing_step)

    assert rows(path) ==
             Enum.map(expected, fn reason ->
               %{
                 "world_id" => 51,
                 "instance_id" => 4,
                 "build" => 16042,
                 "mode" => "unknown",
                 "reason" => reason
               }
             end)
  end

  test "only server motion of the walking player interrupts the leg", ctx do
    path = Path.join(ctx.tmp_dir, "forced.jsonl")
    guid = 123
    origin = {1.0, 0.0, 0.0}
    moved = {9.0, 0.0, 0.0}
    blink = [%{type: :set_position, position: moved, blend: true}]
    turn = [%{type: :set_rotation, rotation: {1.0, 0.0, 0.0}}]
    route = CreatureMovement.path_commands([origin, moved], 4.0)

    WalkTrace.with_output(path, fn trace ->
      for data <- [
            CreatureMovement.encode_unit_command(guid + 1, blink),
            CreatureMovement.encode_unit_command(guid, turn),
            CreatureMovement.encode_unit_command(guid, blink),
            CreatureMovement.encode(guid, route)
          ] do
        trace
        |> WalkTrace.start({51, 4}, origin)
        |> WalkTrace.sent(Wire.move(1, {2.0, 0.0, 0.0}))
        |> WalkTrace.observe([{:server_entity_command, data}], guid)
        |> WalkTrace.finish()
      end
    end)

    assert [
             %{"mode" => "walk"},
             %{"mode" => "walk"},
             %{"mode" => "unknown", "reason" => "server_entity_command"},
             %{"mode" => "unknown", "reason" => "server_entity_command"}
           ] = rows(path)
  end

  test "parallel lanes each write their own complete line", ctx do
    path = Path.join(ctx.tmp_dir, "lanes.jsonl")

    WalkTrace.with_output(path, fn trace ->
      1..8
      |> Task.async_stream(fn instance ->
        trace
        |> WalkTrace.start({51, instance}, {0.0, 0.0, 0.0})
        |> WalkTrace.sent(Wire.move(1, {1.0, 0.0, 0.0}))
        |> WalkTrace.finish()
      end)
      |> Enum.each(fn {:ok, _} -> :ok end)
    end)

    assert Enum.sort(Enum.map(rows(path), & &1["instance_id"])) == Enum.to_list(1..8)
  end
end
