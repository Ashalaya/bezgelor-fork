defmodule BezgelorWorld.Progress.AchievementResendTest do
  @moduledoc """
  An achievement's completion goes to the client once (#2211): the points
  the client shows are the sum of what it was told, so a completed
  achievement told again inflates them until a relog.

  5986 "Protogames Academy Diploma" (type 7) is made of the achievements
  5983, 5984 and 5985.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.ServerAchievementUpdate
  alias BezgelorWorld.Progress.{Achievements, Engine}

  @now ~U[2026-12-14 12:00:00Z]
  @later ~U[2026-12-14 13:00:00Z]
  @diploma 5986
  @parts [5983, 5984, 5985]
  @exile 167

  defp new_state(rows \\ []) do
    Engine.new(
      1,
      "Tester",
      %{level: 20, race: 1, class: 1, faction_id: @exile, active_path: 0, world_id: 426},
      %{achievements: rows, titles: [], active_title: 0, reputations: %{}}
    )
  end

  defp handle(state, event, now \\ @later), do: Engine.handle(state, event, now)

  defp updates(effects), do: for({:send, %ServerAchievementUpdate{} = u} <- effects, do: u)

  # entries the client is sent for achievements the character had already completed
  defp resent(state, effects) do
    for %{achievements: entries} <- updates(effects),
        %{achievement_id: id} <- entries,
        Achievements.completed?(state.achievements, id),
        do: id
  end

  defp completions(effects),
    do:
      for(
        {:telemetry, [:bezgelor, :achievement, :completed], _, meta} <- effects,
        do: meta.achievement_id
      )

  defp grant_all(state) do
    Enum.reduce(@parts, state, fn id, st ->
      st |> handle({:scripted_grant, id}, @now) |> elem(0)
    end)
  end

  test "the parts complete the Diploma once" do
    {state, effects} =
      Enum.reduce(@parts, {new_state(), []}, fn id, {st, acc} ->
        {st, more} = handle(st, {:scripted_grant, id}, @now)
        {st, acc ++ more}
      end)

    assert Achievements.completed?(state.achievements, @diploma)
    assert Enum.count(completions(effects), &(&1 == @diploma)) == 1
  end

  test "a sync after the Diploma completed changes nothing" do
    state = grant_all(new_state())
    assert Achievements.completed?(state.achievements, @diploma)
    points = Achievements.points(state.achievements)

    {again, effects} = handle(state, {:achievement_sync})

    assert resent(state, effects) == []
    assert completions(effects) == []
    assert Achievements.points(again.achievements) == points
  end

  test "a part completed again tells the client nothing" do
    state = grant_all(new_state())

    for id <- @parts do
      {again, effects} = handle(state, {:achievement_completed, id})
      assert resent(state, effects) == [], "part #{id}"
      assert again.achievements == state.achievements
    end
  end

  test "a character loaded with the Diploma completed is not told again" do
    rows =
      for id <- [@diploma | @parts],
          do: %{achievement_id: id, data0: 7, data1: 0, date_completed: @now}

    state = new_state(rows)

    for event <- [{:achievement_sync} | for(id <- @parts, do: {:achievement_completed, id})] do
      {again, effects} = handle(state, event)
      assert resent(state, effects) == [], inspect({event, effects})
      assert completions(effects) == []

      assert Achievements.completed_ids(again.achievements) ==
               Achievements.completed_ids(state.achievements)
    end
  end

  describe "a Protogames Academy run, killed for real" do
    @bosses [67_475, 67_594, 67_663, 67_668, 67_757, 68_096, 67_944]

    defp run_academy(state, now) do
      Enum.reduce(@bosses, {state, []}, fn boss, {st, acc} ->
        {st, more} = handle(st, {:kill, boss, 0}, now)
        {st, acc ++ more}
      end)
    end

    test "the second and third run tell the client nothing about the finished achievements" do
      {state, first} = run_academy(new_state(), @now)
      assert Achievements.completed?(state.achievements, @diploma)
      assert Enum.count(completions(first), &(&1 == @diploma)) == 1
      points = Achievements.points(state.achievements)

      {state, second} = run_academy(state, @later)
      {state, third} = run_academy(state, @later)
      {state, synced} = handle(state, {:achievement_sync})

      for effects <- [second, third, synced] do
        assert resent(state, effects) == []
        assert completions(effects) == []
      end

      assert Achievements.points(state.achievements) == points
    end
  end

  test "an edit of a completed achievement's counter is saved, not sent" do
    state = grant_all(new_state())

    {_state, :ok, effects} =
      Engine.command(state, {:set_achievement_progress, @diploma, 7}, @later)

    assert [{:save_achievements, [%{achievement_id: @diploma, date_completed: @now}]}] = effects
  end

  test "an item used again tells the client nothing about its completed achievement (type 80)" do
    # 2283 "Novice Pharmacognosy I": use one Item2 14838, as a Technologist (tradeskill 16)
    {state, _} = handle(new_state(), {:tradeskill_tiers, %{16 => 1}}, @now)
    {state, first} = handle(state, {:item_consumed, 14_838}, @now)
    assert 2283 in completions(first)

    {_state, again} = handle(state, {:item_consumed, 14_838})
    assert resent(state, again) == []
    assert completions(again) == []
  end
end
