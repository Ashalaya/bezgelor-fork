defmodule BezgelorWorld.Zone.CreatureIndexSwitchTest do
  @moduledoc """
  The switch and the check of the creature index (`Zone.CreatureIndex`): off, `in_range/5` walks every creature
  even when the index is wrong; on, it serves the index; the check gives the walk's answer, logs a mismatch with
  creature ids and positions (rate limited) and counts it; the staff command sets all of it at run time.
  Global settings, so not async.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias BezgelorWorld.Zone.{CreatureIndex, Creatures}

  setup do
    before = CreatureIndex.settings()
    on_exit(fn -> CreatureIndex.put_settings(before.use, before.check_every) end)
    :ok
  end

  defp zone_with_creatures do
    Enum.reduce(1..40, Creatures.new(1), fn i, cs ->
      {{:ok, _}, cs} = Creatures.spawn(cs, rem(i, 3) + 1, {5000.0 + i * 3.0, 0.0, 5000.0})
      cs
    end)
  end

  # The index with the creatures filed nowhere: a wrong index, as a writer that bypassed put/2 would leave it.
  defp wrong_index(cs), do: %{cs | grid: %{}, grid_cells: %{}, grid_mobile: %{}}

  defp now, do: System.monotonic_time(:millisecond)

  test "off, the walk answers even with a wrong index; on, the index answers" do
    cs = zone_with_creatures()
    wrong = wrong_index(cs)
    t = now()
    q = {5030.0, 0.0, 5000.0}

    CreatureIndex.put_settings(false, 0)

    assert length(Creatures.in_range(wrong, q, 40.0, false, t)) ==
             length(Creatures.in_range(cs, q, 40.0, false, t))

    assert length(Creatures.in_range(wrong, q, 40.0, false, t)) > 0

    CreatureIndex.put_settings(true, 0)
    assert Creatures.in_range(wrong, q, 40.0, false, t) == []
    assert length(Creatures.in_range(cs, q, 40.0, false, t)) > 0
  end

  test "the switch takes effect at once, on a zone that is already running" do
    cs = zone_with_creatures()
    wrong = wrong_index(cs)
    q = {5030.0, 0.0, 5000.0}
    t = now()

    CreatureIndex.put_settings(true, 0)
    assert Creatures.in_range(wrong, q, 40.0, false, t) == []

    CreatureIndex.put_settings(false, 0)
    refute Creatures.in_range(wrong, q, 40.0, false, t) == []
  end

  test "check: a wrong index is caught, logged without the query, counted, and the walk's answer is given" do
    cs = zone_with_creatures()
    wrong = wrong_index(cs)
    t = now()

    # Off the creatures' grid (they sit at multiples of 3 m), so the log's text cannot match it by chance.
    q = {5031.5, 0.0, 5000.0}
    walked = Creatures.in_range_walk(cs, q, 40.0, false, t)

    CreatureIndex.put_settings(false, 1)

    log =
      capture_log(fn ->
        for _ <- 1..5,
            do: assert(Creatures.in_range(wrong, q, 40.0, false, t) |> length() == length(walked))
      end)

    # One line in the window: rate limited, and it names creatures by guid and position, not the query.
    assert log =~ "[CreatureIndex] world 1"
    assert length(Regex.scan(~r/\[CreatureIndex\]/, log)) == 1
    assert log =~ "guid "
    refute log =~ inspect(q)

    assert "Creature index: off" <> _ = CreatureIndex.run(["off"])
    assert CreatureIndex.run(["status"]) =~ "mismatches"
  end

  test "check on a right index counts the checks and finds no mismatch" do
    cs = zone_with_creatures()
    t = now()
    CreatureIndex.put_settings(true, 1)

    log =
      capture_log(fn ->
        for n <- 1..10, do: Creatures.in_range(cs, {5000.0 + n, 0.0, 5000.0}, 25.0, false, t)
      end)

    refute log =~ "[CreatureIndex]"
  end

  test "the staff command sets the switch and the check, and reports them" do
    assert CreatureIndex.run(["on"]) =~ "on"
    assert %{use: true} = CreatureIndex.settings()

    assert CreatureIndex.run(["check", "50"]) =~ "1 in 50"
    assert %{check_every: 50} = CreatureIndex.settings()

    assert CreatureIndex.run(["off"]) =~ "off"
    assert %{use: false} = CreatureIndex.settings()

    assert CreatureIndex.run(["check", "off"]) =~ "off"
    assert %{check_every: 0} = CreatureIndex.settings()

    assert CreatureIndex.run(["check", "many"]) =~ "Usage"
    assert CreatureIndex.run([]) =~ "Usage"
    assert CreatureIndex.run(["status"]) =~ "Creature index: off; check: off"
  end

  test "a zone whose creatures wander is checked every query with no false mismatch" do
    CreatureIndex.put_settings(true, 1)
    t = now()

    log =
      capture_log(fn ->
        Enum.reduce(0..30, zone_with_creatures(), fn n, cs ->
          {cs, _} = Creatures.tick(cs, %{}, t + n * 500, idle: true)
          assert Creatures.in_range(cs, {5030.0, 0.0, 5000.0}, 60.0, false, t + n * 500) != []
          cs
        end)
      end)

    refute log =~ "[CreatureIndex]"
  end
end
