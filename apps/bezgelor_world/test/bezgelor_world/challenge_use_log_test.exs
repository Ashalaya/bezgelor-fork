defmodule BezgelorWorld.ChallengeUseLogTest do
  @moduledoc """
  What `Challenge.event/4` says about a used unit that a challenge of the player's takes
  (Pilfering Pearls, 328: the Seaspine Mollusk 26462): counted (a use also starts the unlocked challenge),
  or unlocked but not started.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Challenge

  @pearls 328
  @mollusk 26_462

  defp groups,
    do:
      Enum.uniq(
        BezgelorWorld.Quest.Relations.target_groups(@mollusk) ++
          Challenge.creature_groups(@mollusk)
      )

  defp logs(out), do: for({:log, _level, message} <- out, do: message)

  test "an active Pearls run counts the use and says so" do
    {s, _} = Challenge.unlock(%Challenge{}, @pearls, 0)
    {s, _} = Challenge.activate(s, @pearls, 1_000, %{force: true})

    {s, out} = Challenge.event(s, {:activate, @mollusk, groups()}, 2_000)

    assert s.active[@pearls].count == 1
    assert logs(out) == ["used creature #{@mollusk}: counted for [#{@pearls}]"]
  end

  test "a mollusk starts an unlocked Pearls, and the use counts" do
    {s, _} = Challenge.unlock(%Challenge{}, @pearls, 0)

    {s, out} = Challenge.event(s, {:activate, @mollusk, groups()}, 2_000)

    assert s.active[@pearls].count == 1
    assert "used creature #{@mollusk}: counted for [#{@pearls}]" in logs(out)
  end

  # One challenge of a type runs at a time: with Record Time (315, also Collect) running, the
  # mollusk cannot start Pearls, and the log says so.
  test "an unlocked Pearls that cannot start says it waits for the challenge log" do
    {s, _} = Challenge.unlock(%Challenge{}, @pearls, 0)
    {s, _} = Challenge.unlock(s, 315, 0)
    {s, _} = Challenge.activate(s, 315, 1_000, %{force: true})

    {s, out} = Challenge.event(s, {:activate, @mollusk, groups()}, 2_000)

    refute Map.has_key?(s.active, @pearls)
    assert [message] = logs(out)

    assert message =~
             "used creature #{@mollusk}: not counted, [#{@pearls}] unlocked but not started"
  end

  test "a mollusk that already counted for the run (`except`) counts no more; crediting names the run" do
    {s, _} = Challenge.unlock(%Challenge{}, @pearls, 0)
    {s, _} = Challenge.activate(s, @pearls, 1_000, %{force: true})
    assert Challenge.crediting(s, {:activate, @mollusk, groups()}) == [@pearls]
    assert Challenge.crediting(s, {:activate, 1, []}) == []

    {s, _} = Challenge.event(s, {:activate, @mollusk, groups()}, 2_000)
    {s, out} = Challenge.event(s, {:activate, @mollusk, groups()}, 3_000, %{}, [@pearls])

    assert s.active[@pearls].count == 1
    assert logs(out) == []
  end

  test "a unit no challenge of the player's takes is not logged" do
    {s, _} = Challenge.unlock(%Challenge{}, @pearls, 0)
    {_s, out} = Challenge.event(s, {:activate, 1, []}, 2_000)
    assert logs(out) == []
  end
end
