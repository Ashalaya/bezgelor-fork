defmodule BezgelorCore.RestCycleTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorCore.RestCycle

  # A Shoveljaw Crusher's entry (creature_rest_cycles.json) and a Whimthorn's.
  @crusher %{rest_ms: {30_000, 90_000}, rise_ms: 5_000, walk_m: {3, 8}, settle_ms: 2_000, down_ms: 6_700}
  @whimthorn %{rest_ms: {60_000, 60_000}, rise_ms: 0, walk_m: {0, 0}, settle_ms: 3_000}

  defp always(x), do: fn -> x end

  test "spawned lying; the first rest is a random part of the longest, so a camp does not rise together" do
    assert RestCycle.lying?(RestCycle.spawned())
    assert {:none, %{phase: :asleep, at: at}} = RestCycle.step(RestCycle.spawned(), @crusher, 0, false, always(0.5))
    assert at == 45_001
    assert {:none, %{at: 1}} = RestCycle.step(RestCycle.spawned(), @crusher, 0, false, always(0.0))
  end

  test "lies until its time, gets up, walks, stands a moment and lies down again" do
    asleep = %{phase: :asleep, at: 10_000}
    assert RestCycle.step(asleep, @crusher, 9_999, false) == {:none, asleep}

    assert {:rise, %{phase: :rising, at: 15_000} = rising} = RestCycle.step(asleep, @crusher, 10_000, false)
    refute RestCycle.lying?(rising)
    assert RestCycle.step(rising, @crusher, 14_999, false) == {:none, rising}

    assert {{:walk, metres}, %{phase: :walking} = walking} =
             RestCycle.step(rising, @crusher, 15_000, false, always(0.5))

    assert metres == 5.5

    # Still walking: nothing; stopped: stands `settle_ms`.
    assert RestCycle.step(walking, @crusher, 18_000, true) == {:none, walking}
    assert {:none, %{phase: :awake, at: 20_000} = awake} = RestCycle.step(walking, @crusher, 18_000, false)

    # The way down (`down_ms`), then it holds the rest pose and rests.
    assert {:lie_down, %{phase: :lying_down, at: 26_700} = lying_down} = RestCycle.step(awake, @crusher, 20_000, false)
    assert RestCycle.lying?(lying_down)
    assert RestCycle.step(lying_down, @crusher, 26_699, false) == {:none, lying_down}
    assert {:hold, %{phase: :asleep, at: at}} = RestCycle.step(lying_down, @crusher, 26_700, false, always(0.0))
    assert at == 56_700
    assert {:hold, %{at: 116_699}} = RestCycle.step(lying_down, @crusher, 26_700, false, always(0.99999))
  end

  test "walks between the shortest and the longest distance" do
    rising = %{phase: :rising, at: 0}
    assert {{:walk, 3.0}, _} = RestCycle.step(rising, @crusher, 0, false, always(0.0))
    assert {{:walk, m}, _} = RestCycle.step(rising, @crusher, 0, false, always(0.99999))
    assert m > 7.99 and m < 8
  end

  test "disturbed (a fight, a respawn): stands settle_ms where it is, then lies down" do
    assert {:none, %{phase: :awake, at: 102_000} = awake} = RestCycle.step(nil, @crusher, 100_000, false)
    assert {:lie_down, %{phase: :lying_down}} = RestCycle.step(awake, @crusher, 102_000, false)
  end

  test "one that does not walk (a Whimthorn) lies until it is disturbed" do
    asleep = %{phase: :asleep, at: nil}
    assert RestCycle.step(asleep, @whimthorn, 10_000_000, false) == {:none, asleep}

    assert {:none, %{phase: :awake, at: 3_000} = awake} = RestCycle.step(nil, @whimthorn, 0, false)
    # No way down of its own (`down_ms` 0): it holds the pose on the next tick.
    assert {:lie_down, %{phase: :lying_down} = lying_down} = RestCycle.step(awake, @whimthorn, 3_000, false)
    assert {:hold, %{phase: :asleep} = down} = RestCycle.step(lying_down, @whimthorn, 3_000, false)
    assert RestCycle.step(down, @whimthorn, 10_000_000, false) == {:none, down}
  end
end
