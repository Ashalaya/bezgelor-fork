defmodule BezgelorCore.WallClock do
  @moduledoc """
  The wall clock a quest's day is read from (`BezgelorWorld.Quest.HolidayDailies`): the
  client's daily reset at 10:00 UTC makes "today" a date, and a holiday's rotation offers a
  different three quests each date.

  TEST-ONLY shift: a test of a daily has to run on a date the rotation offers its quest, and
  which date a suite runs on is not ours to choose. A test build can move the clock by an
  offset in milliseconds (`put_offset!/1`); every other build reads `DateTime.utc_now/0` and
  never looks at the application environment (`@test_build` is evaluated when this module is
  compiled), as `BezgelorCore.TimeScale` and `BezgelorWorld.Loot.Seed` do.
  """

  @test_build Mix.env() == :test

  @doc "The current time: `DateTime.utc_now/0`, moved by the test offset when a test build has set one."
  @spec now() :: DateTime.t()
  def now do
    case offset() do
      ms when is_integer(ms) and ms != 0 -> DateTime.add(DateTime.utc_now(), ms, :millisecond)
      _ -> DateTime.utc_now()
    end
  end

  @doc "The offset in force in milliseconds: 0 (none) unless a test build has set one."
  @spec offset() :: integer()
  def offset do
    if @test_build, do: Application.get_env(:bezgelor_core, :wall_clock_offset_ms, 0), else: 0
  end

  @doc """
  Move the clock by `ms` milliseconds (negative moves it back); test builds only: any other
  build raises. It is an offset from the real clock, so a test sets it before what it plays
  and `reset!/0` puts the clock back.
  """
  @spec put_offset!(integer()) :: integer()
  def put_offset!(ms) do
    unless @test_build,
      do: raise(ArgumentError, "the wall clock offset exists only in a test build")

    unless is_integer(ms),
      do: raise(ArgumentError, "a wall clock offset is milliseconds, got: #{inspect(ms)}")

    Application.put_env(:bezgelor_core, :wall_clock_offset_ms, ms)
    ms
  end

  @doc "Drop the offset. Test builds only: any other build raises."
  @spec reset!() :: :ok
  def reset! do
    unless @test_build,
      do: raise(ArgumentError, "the wall clock offset exists only in a test build")

    Application.delete_env(:bezgelor_core, :wall_clock_offset_ms)
    :ok
  end

  @doc """
  The offset, in whole days, that moves the clock from `from` onto the date of `at`: a whole
  number of days keeps the time of day, so a quest day (`BezgelorWorld.Quest.HolidayDailies.day/1`)
  moves by the same number of days.

  The offset is measured from a reading of the clock `put_offset!/1` is applied to (the system
  clock, not `now/0`, which the offset already moved), so the caller passes the reading it took
  as `from`: one read of the clock is what keeps the date it lands on the date asked for, even
  when the run crosses a quest day's reset in between the two.
  """
  @spec offset_to_day(DateTime.t(), DateTime.t()) :: integer()
  def offset_to_day(%DateTime{} = at, %DateTime{} = from) do
    Date.diff(DateTime.to_date(at), DateTime.to_date(from)) * 86_400_000
  end
end
