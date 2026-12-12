defmodule BezgelorCore.RestCycleTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorCore.RestCycle

  # A Shoveljaw Crusher's entry (creature_rest_cycles.json) and a Whimthorn's.
  @crusher %{rest_ms: {30_000, 90_000}, rise_ms: 5_000, walk_m: {3, 8}, settle_ms: 2_000}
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

    assert {:lie_down, %{phase: :asleep, at: at}} = RestCycle.step(awake, @crusher, 20_000, false, always(0.0))
    assert at == 50_000
    assert {:lie_down, %{at: 109_999}} = RestCycle.step(awake, @crusher, 20_000, false, always(0.99999))
  end

  test "walks between the shortest and the longest distance" do
    rising = %{phase: :rising, at: 0}
    assert {{:walk, 3.0}, _} = RestCycle.step(rising, @crusher, 0, false, always(0.0))
    assert {{:walk, m}, _} = RestCycle.step(rising, @crusher, 0, false, always(0.99999))
    assert m > 7.99 and m < 8
  end

  test "disturbed (a fight, a respawn): stands settle_ms where it is, then lies down" do
    assert {:none, %{phase: :awake, at: 102_000} = awake} = RestCycle.step(nil, @crusher, 100_000, false)
    assert {:lie_down, %{phase: :asleep}} = RestCycle.step(awake, @crusher, 102_000, false)
  end

  test "one that does not walk (a Whimthorn) lies until it is disturbed" do
    asleep = %{phase: :asleep, at: nil}
    assert RestCycle.step(asleep, @whimthorn, 10_000_000, false) == {:none, asleep}

    assert {:none, %{phase: :awake, at: 3_000} = awake} = RestCycle.step(nil, @whimthorn, 0, false)
    assert {:lie_down, %{phase: :asleep} = down} = RestCycle.step(awake, @whimthorn, 3_000, false)
    assert RestCycle.step(down, @whimthorn, 10_000_000, false) == {:none, down}
  end
end
