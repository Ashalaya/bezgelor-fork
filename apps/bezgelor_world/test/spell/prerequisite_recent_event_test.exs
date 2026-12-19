defmodule BezgelorWorld.Spell.PrerequisiteRecentEventTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Prerequisite

  # Prerequisite 23947: a critical (kind 6) in the last 5000 ms.
  @row 23_947

  defp unit(events), do: %{guid: 1, type: :player, recent_events: events}

  test "met just after a critical, not after the window or without one" do
    now = System.monotonic_time(:millisecond)
    assert Prerequisite.met?(@row, unit(%{6 => now}))
    refute Prerequisite.met?(@row, unit(%{6 => now - 6000}))
    refute Prerequisite.met?(@row, unit(%{8 => now}))
    refute Prerequisite.met?(@row, unit(%{}))
  end
end
