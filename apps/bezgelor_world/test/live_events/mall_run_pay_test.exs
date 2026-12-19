defmodule BezgelorWorld.LiveEvents.MallRunPayTest do
  @moduledoc """
  What the SuperMall's run pays (owner decision 2026-12-19: "pay on every completed run, like
  retail"): when the run is completed, that is when the Main Event's step 4577 succeeds, each member
  of the event is paid 25 ColdCash plus 10 for each station won while they were a member. There is no
  daily limit, so a second completed run pays again, and nothing is stored: the count lives in the
  event, by character id.

  The run is the one the 679 definition draws from its finished stations (`run.finished`); the
  steps are the drawn run's `sequence`, succeeded in order as a group would, with the Main Event's
  stages counting the units the definition's `credit` names. The pay reaches the zone as
  `{:run_pay, guid, character_id, {:currency, type, amount}}`, one for each member, once.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @event 679
  @cold_cash 9
  @main 4577
  @stages [5060, 5061, 5062]

  @a %{guid: 0x2000_0021, character_id: 9_001, name: "Ann", class: 1, path: 0, level: 20}
  @b %{guid: 0x2000_0022, character_id: 9_002, name: "Bo", class: 2, path: 0, level: 20}
  @c %{guid: 0x2000_0023, character_id: 9_003, name: "Cy", class: 3, path: 0, level: 20}

  setup do
    Definitions.reload()
    :ok
  end

  defp definition, do: Definitions.get(@event)

  # A run drawn with `seed` and the players in it; `{event, outputs so far}`.
  defp start(seed, players) do
    drawn = Run.draw(definition(), seed)
    {e, out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)

    Enum.reduce(players, {e, out}, fn p, {e, out} ->
      {e, o} = PublicEvent.join(e, p, 1)
      {e, out ++ o}
    end)
  end

  defp step({e, out}, id) do
    {e, o} = PublicEvent.succeed(e, id, 10)
    {e, out ++ o}
  end

  # The steps of the run from `from` up to, not including, the Main Event's own step.
  defp steps_before_main(e) do
    e.definition.sequence |> List.flatten() |> Enum.take_while(&(&1 != @main))
  end

  defp clear_stage({e, out}, stage, killer) do
    creatures = Map.get(definition().credit[stage] || %{}, :kill, [])
    n = Map.get(definition().counts, stage, 1)

    creatures
    |> Enum.flat_map(&List.duplicate(&1, n))
    |> Enum.with_index()
    |> Enum.reduce({e, out}, fn {creature, i}, {e, out} ->
      {e, o} = PublicEvent.unit_killed(e, 8_000_000 + i, creature, [], killer, 20 + i)
      {e, out ++ o}
    end)
  end

  defp stations_only({e, out}) do
    Enum.reduce(steps_before_main(e) -- [@main | @stages], {e, out}, &step(&2, &1))
  end

  defp finale({e, out}, killer) do
    Enum.reduce(@stages, {e, out}, &clear_stage(&2, &1, killer))
  end

  defp pays(out), do: for({:run_pay, guid, cid, pay} <- out, do: {guid, cid, pay})

  test "a solo run pays the Main Event and each station won, once, when the run is completed" do
    {e, out} = start(424_242, [@a]) |> stations_only()

    # The stations are won, and nothing is paid yet: the pay waits for the end of the run.
    assert e.status == :active
    assert pays(out) == []

    {e, out} = finale({e, out}, @a.guid)

    stations = length(Run.draw(definition(), 424_242).stations)
    assert stations == 1

    assert e.status == :success, "the run did not complete: #{e.status}"
    assert pays(out) == [{@a.guid, @a.character_id, {:currency, @cold_cash, 25 + stations * 10}}]
    assert 25 + stations * 10 == 35
  end

  test "a group of three is paid each, once" do
    {e, out} = start(7, [@a, @b, @c]) |> stations_only() |> finale(@a.guid)

    assert e.status == :success

    assert Enum.sort(pays(out)) ==
             Enum.sort(
               for p <- [@a, @b, @c], do: {p.guid, p.character_id, {:currency, @cold_cash, 35}}
             )
  end

  test "a win of a station is its last step, not a kill or a step in the middle of it" do
    {e, out} = start(3, [@a])
    run = Run.draw(definition(), 3)
    [first | _] = run.stations
    [gather, last] = Enum.map(first, &hd/1)

    {e, out} = step({e, out}, hd(List.flatten(run.sequence)))
    {e, out} = step({e, out}, gather)

    # The gather is not the station: nothing is won yet.
    assert e.run_wins == %{}
    assert pays(out) == []

    {e, _out} = step({e, out}, last)
    assert e.run_wins == %{@a.character_id => MapSet.new([Run.station_id(run, first)])}

    # A kill is progress, never a win: the Main Event's units dying pay nothing until 4577 succeeds.
    {e, out} = start(3, [@a]) |> stations_only() |> clear_stage(5060, @a.guid)
    assert e.status == :active
    assert pays(out) == []
  end

  test "someone who arrives for the Main Event is paid 25, not the stations before them" do
    {e, out} = start(11, [@a]) |> stations_only()

    {e, o} = PublicEvent.join(e, @b, 20)
    {e, out} = finale({e, out ++ o}, @a.guid)

    assert e.status == :success

    assert Enum.sort(pays(out)) ==
             Enum.sort([
               {@a.guid, @a.character_id, {:currency, @cold_cash, 35}},
               {@b.guid, @b.character_id, {:currency, @cold_cash, 25}}
             ])
  end

  test "someone who leaves after one station is paid nothing" do
    run = Run.draw(definition(), 5)
    [first | _] = run.stations

    {e, out} = start(5, [@a, @b])
    {e, out} = Enum.reduce(hd(run.sequence), {e, out}, &step(&2, &1))
    {e, out} = Enum.reduce(first, {e, out}, fn s, acc -> step(acc, hd(s)) end)

    {e, o} = PublicEvent.leave(e, @b.guid, :left)

    {e, out} =
      Enum.reduce(steps_before_main(e) -- [@main | @stages], {e, out ++ o}, &step(&2, &1))

    {e, out} = finale({e, out}, @a.guid)

    assert e.status == :success
    assert pays(out) == [{@a.guid, @a.character_id, {:currency, @cold_cash, 35}}]
  end

  test "a lost run pays nothing, and neither does one that is ended without finishing" do
    {e, out} = start(8, [@a]) |> stations_only()
    {e, o} = PublicEvent.finish(e, :failure, 99)
    assert e.status == :failure
    assert pays(out ++ o) == []

    {e, out} = start(8, [@a]) |> stations_only()
    {e, o} = PublicEvent.reset(e, 99)
    assert e.status == :failure
    assert pays(out ++ o) == []
  end

  test "the run pays once: a second success of the Main Event's step pays nothing more" do
    {e, out} = start(424_242, [@a]) |> stations_only() |> finale(@a.guid)
    assert length(pays(out)) == 1
    assert e.run_paid

    # (a run that was already paid, when its last stage is cleared, pays nothing more)
    {e, out} = start(424_242, [@a]) |> stations_only() |> clear_stage(5060, @a.guid)
    {e, out} = clear_stage({e, out}, 5061, @a.guid)
    paid = %{e | run_paid: true}
    {e, out} = clear_stage({paid, out}, 5062, @a.guid)
    assert e.status == :success
    assert pays(out) == []
  end

  test "a second run the same day pays again: there is no daily limit" do
    first = Run.draw(definition(), 100)
    second = Run.draw_again(definition(), first)

    {e1, out1} = start(100, [@a]) |> stations_only() |> finale(@a.guid)
    assert pays(out1) == [{@a.guid, @a.character_id, {:currency, @cold_cash, 35}}]

    {e2, out2} = start(second.seed, [@a]) |> stations_only() |> finale(@a.guid)
    assert e1.status == :success and e2.status == :success
    assert pays(out2) == [{@a.guid, @a.character_id, {:currency, @cold_cash, 35}}]
  end

  test "the amounts are the data's: a completed run's pay follows the number of stations won" do
    assert Run.payout(definition(), 0) == {:currency, @cold_cash, 25}
    assert Run.payout(definition(), 1) == {:currency, @cold_cash, 35}
    assert Run.payout(definition(), 2) == {:currency, @cold_cash, 45}
    assert Run.payout(definition(), 5) == {:currency, @cold_cash, 75}

    reward = definition().run.reward
    assert reward["currency"] == @cold_cash
    assert reward["station"] == 10
    assert reward["main_event"] == 25
    refute Map.has_key?(reward, "period"), "the data still names a period"

    # Nothing is stored: there is no daily table behind the run.
    refute Code.ensure_loaded?(BezgelorDb.RunRewards)
  end

  # The Bargain Basement run out of time as the game plays it: the gather is done, the four minutes
  # (4608) fail, and the station's script then succeeds the count (4485) so the run can go on.
  defp lost_on_time({e, out}) do
    steps = e.definition.sequence |> List.flatten() |> Enum.take_while(&(&1 != @main))
    {opening, rest} = Enum.split_while(steps, &(&1 != 4609))
    {e, out} = Enum.reduce(opening ++ [4609], {e, out}, &step(&2, &1))
    {e, o} = PublicEvent.fail(e, 4608, 15)
    {e, out} = {e, out ++ o}

    step({e, out}, 4485)
    |> then(fn acc -> Enum.reduce(rest -- [4609, 4485], acc, &step(&2, &1)) end)
  end

  test "a station that ran out of time is not won: the run pays the Main Event only" do
    {e, out} = start(424_242, [@a]) |> lost_on_time()
    assert e.objectives[4608].status == :failed
    assert e.objectives[4485].status == :succeeded, "the run did not move on"
    assert e.run_wins == %{}, "a lost station was counted as won"

    {e, out} = finale({e, out}, @a.guid)

    assert e.status == :success
    assert pays(out) == [{@a.guid, @a.character_id, {:currency, @cold_cash, 25}}]
  end

  test "running out of time does not hand over the bobbleheads' medal points" do
    {e, _out} = start(424_242, [@a]) |> lost_on_time() |> finale(@a.guid)

    refute e.objectives[4572].status == :succeeded,
           "4572 (five bobbleheads) succeeded with none found"

    assert PublicEvent.medal_points(e) == 300

    assert PublicEvent.medal_tier(e, 0) == 0,
           "a medal for a run that won nothing but the Main Event"
  end

  describe "the medal" do
    test "a run without any bonus is not gold, and a run with every bonus is" do
      {e, _} = start(424_242, [@a]) |> stations_only() |> finale(@a.guid)
      assert e.status == :success
      least = PublicEvent.medal_points(e)
      assert PublicEvent.tier(e, least) < 3, "gold for the least run (#{least} points)"
      assert PublicEvent.medal_tier(e, 0) < 3

      # Every bonus there is: the Bargain Basement's goal and bobbleheads, and the Ferris Wheel
      # Heights, which stands beside the run (its gather is open from the start) with its slanks, nests
      # and unique slank.
      {e, _} = start(424_242, [@a]) |> stations_only()
      {e, out} = Enum.reduce([4608, 4572, 4566, 4488, 4489], {e, []}, &step(&2, &1))
      {e, _out} = finale({e, out}, @a.guid)

      full = PublicEvent.medal_points(e)
      assert full > least
      assert PublicEvent.medal_tier(e, 0) == 3, "no gold with every bonus (#{full} points)"
    end

    test "the run with the Basement and the Ferris Wheel has thresholds of 400, 600 and 800" do
      assert definition().medal == :points
      assert definition().threshold_shares == [20, 60, 100]

      # The Main Event's own 300 points are earned by finishing and earn no medal; on top of them the
      # run offers the Basement's goal and bobbleheads (100 each) and the Ferris Wheel's three goals
      # (100 each, opened by its script): 500 points, of which bronze needs a fifth, silver three
      # fifths and gold all.
      {e, _} = start(424_242, [@a])
      assert e.objectives[@main].def.medal_points == 300
      assert e.thresholds == [400, 600, 800]
    end

    # The medal of a run that played `goals` (objective ids succeeded on top of its stations in time).
    defp medal_after(run, goals) do
      {e, out} = Enum.reduce(goals, run, &step(&2, &1))
      {e, _out} = finale({e, out}, @a.guid)
      assert e.status == :success
      {PublicEvent.medal_points(e), PublicEvent.medal_tier(e, 0)}
    end

    test "each goal moves the medal as the thresholds say, and a lost Basement is not gold" do
      in_time = fn -> start(424_242, [@a]) |> stations_only() end
      lost = fn -> start(424_242, [@a]) |> lost_on_time() end

      assert {400, 1} = medal_after(in_time.(), [])
      assert {500, 1} = medal_after(in_time.(), [4572])
      assert {600, 2} = medal_after(in_time.(), [4566, 4488])
      assert {700, 2} = medal_after(in_time.(), [4572, 4566, 4488])
      assert {800, 3} = medal_after(in_time.(), [4572, 4566, 4488, 4489])

      # A Basement that ran out of time scores nothing (300): two Ferris goals are 500, no gold.
      assert {300, 0} = medal_after(lost.(), [])
      assert {500, 1} = medal_after(lost.(), [4566, 4488])
      assert {700, 2} = medal_after(lost.(), [4566, 4488, 4489, 4572])
    end

    test "a longer run has higher thresholds, and finishing alone is no medal at any length" do
      one = definition()
      five = put_in(one, [:run, :finished], nil)

      thresholds = fn definition ->
        drawn = Run.draw(definition, 1)
        {e, _} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)
        {length(drawn.stations), e.thresholds}
      end

      assert {1, [b1, _, g1]} = thresholds.(one)
      assert {5, [b5, _, g5]} = thresholds.(five)
      assert g5 > g1 and b5 > b1
      assert b1 > 300 and b5 > 300, "the Main Event's 300 points alone are a medal"
    end
  end
end
