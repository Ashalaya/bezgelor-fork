defmodule BezgelorCore.WallClockTest do
  @moduledoc """
  The test-only shift of the wall clock (`docs/design/designed-values.md`, the daily rotation):
  the offset a test build sets, the clock it reads, and the helper that moves the clock onto a
  date without a second read of the real clock.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.WallClock

  @day 86_400_000

  setup do
    on_exit(fn -> WallClock.reset!() end)
    :ok
  end

  test "with no offset the clock is the system clock" do
    assert WallClock.offset() == 0
    assert_in_delta DateTime.diff(WallClock.now(), DateTime.utc_now(), :second), 0, 1
  end

  test "an offset moves the clock by it, and reset! drops it" do
    WallClock.put_offset!(2 * @day)

    assert WallClock.offset() == 2 * @day

    before = DateTime.utc_now()
    now = WallClock.now()
    after_read = DateTime.utc_now()

    assert DateTime.compare(now, DateTime.add(before, 2 * @day, :millisecond)) != :lt
    assert DateTime.compare(now, DateTime.add(after_read, 2 * @day, :millisecond)) != :gt

    WallClock.reset!()
    assert WallClock.offset() == 0
    assert_in_delta DateTime.diff(WallClock.now(), DateTime.utc_now(), :second), 0, 1
  end

  test "offset_to_day/2 lands the clock on the date of the instant, whatever offset is in force" do
    # The offset is measured from the system clock, which put_offset!/1 moves the clock from: with
    # two days set, one more day is a three-day offset, not one.
    WallClock.put_offset!(2 * @day)
    from = DateTime.utc_now()
    at = DateTime.add(from, 3, :day)

    assert WallClock.offset_to_day(at, from) == 3 * @day

    WallClock.reset!()
    WallClock.put_offset!(WallClock.offset_to_day(at, DateTime.utc_now()))
    assert DateTime.to_date(WallClock.now()) == DateTime.to_date(at)
  end

  test "offset_to_day/2 measures from the reading the caller took, so one read sets the clock" do
    # The reading and the dates named come from the system clock: the offset is applied to the real
    # clock, so a fixed date would hold on one day only.
    from = DateTime.utc_now()
    ahead = %{DateTime.add(from, 4, :day) | hour: 12, minute: 0, second: 0, microsecond: {0, 0}}
    behind = %{DateTime.add(from, -3, :day) | hour: 23, minute: 0, second: 0, microsecond: {0, 0}}

    assert WallClock.offset_to_day(ahead, from) == 4 * @day, "forward"
    assert WallClock.offset_to_day(behind, from) == -3 * @day, "back"

    WallClock.put_offset!(WallClock.offset_to_day(ahead, from))
    assert DateTime.to_date(WallClock.now()) == DateTime.to_date(ahead)
  end

  test "a clock reading taken before the daily reset still sets the day it names" do
    # The offset is worked out from the reading the caller took, so a run that crosses 10:00 UTC
    # between the reading and the offset lands on the date it chose, not on the day after.
    now = DateTime.utc_now()
    reading = %{now | hour: 9, minute: 59, second: 59}
    at = DateTime.add(reading, 1, :day)
    offset = WallClock.offset_to_day(at, reading)

    WallClock.reset!()
    WallClock.put_offset!(offset)

    assert DateTime.to_date(WallClock.now()) == DateTime.to_date(at)
  end
end
