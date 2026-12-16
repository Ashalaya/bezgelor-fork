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

  import BezgelorWorld.DayOne.Walk

  @moduletag :exolab_walk
  @moduletag timeout: 600_000

  if System.get_env("EXOLAB_WALK_DIR") in [nil, ""] do
    @moduletag skip: "set EXOLAB_WALK_DIR to export both walks"
  end

  @world 2173
  @height -151.9

  setup do
    setup_walk("EXOLAB_WALK_DIR")
  end

  test "the zone accepts the center shortcut and the west control", %{port: port, dir: dir} do
    with_bot(port, @world, fn bot ->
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
    end)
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

  defp walk(bot, x) do
    bot = place(bot, @world, {x, @height, -168.0})
    target = {x, @height, -160.0}
    {bot, [start | steps]} = record_walk(bot, [[target]])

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
    bot = place(bot, @world, hd(points))
    legs = [tl(points), tl(Enum.reverse(points))]
    {_bot, positions} = record_walk(bot, legs)
    Enum.map(positions, &Tuple.to_list/1)
  end
end
