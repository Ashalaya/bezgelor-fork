defmodule BezgelorWorld.ChallengeKillWeightsTest do
  @moduledoc """
  A kill counts for a Combat challenge that is not time-tiered by the creature's weight, its
  XpMultiplier over a Grunt's: retail recordings show a Whimwood Barbtail (Superior) taking Buzz Off
  to 82% of bronze at once and Whimwood Stingers (Grunts) adding about a quarter each, and Fresh
  Hatchlings (Fodder) adding 6-7% of Skittering Slaughter's bronze each. A challenge with flags 0x20
  and 0x80 counts every kill as 1, as five recorded runs show, and one whose HUD draws CurrentCount
  (flag 0x40 or 0x100, or a goal of 1) gains at least 1 per kill (docs/design/designed-values.md).
  """
  # async: false: one test sets :challenge_kill_weights.
  use ExUnit.Case, async: false

  alias BezgelorProtocol.Packets.World.{ServerChallengeResult, ServerChallengeUpdate}
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.PlayerChallenges

  # 48 "Buzz Off": Combat, TargetGroup 1653 (Whimwood Buzzbings), tiers 4/6/8.
  @buzz_off 48
  @buzz_off_tg 1653
  # 1084 "Feather in Your Cap": Collect, counts kills of its reward pane's creatures (8712).
  @feathers 1084
  @feathers_pane 8712

  @spiderbot 21_975
  @hatchling 51_596
  @birther 45_809
  @barbtail 61_754
  @swarmer 17_089

  defp running(id) do
    {s, _} = Challenge.unlock(%Challenge{}, id, 0)
    {s, _} = Challenge.activate(s, id, 0, %{force: true})
    s
  end

  defp kill(s, cid, groups, credit),
    do: Challenge.event(s, {:kill, cid, groups}, 1_000, %{kill_credit: credit})

  defp completion(out) do
    for {:send, %ServerChallengeUpdate{challenges: cs}} <- out,
        c <- cs,
        do: c.objective_completion
  end

  defp results(out),
    do:
      for(
        {:send, %ServerChallengeResult{result: r, data: d}} <- out,
        do: {ServerChallengeResult.result(r), d}
      )

  test "a kill is worth the creature's XpMultiplier over a Grunt's" do
    assert PlayerChallenges.kill_credit(@spiderbot, 16) == 1.0
    assert PlayerChallenges.kill_credit(@hatchling, 12) == 0.4
    assert PlayerChallenges.kill_credit(@birther, 24) == 2.0
    assert PlayerChallenges.kill_credit(@barbtail, 20) == 3.5
  end

  test "an unknown creature, one of difficulty 0 or one with an XpMultiplier of 0 counts 1" do
    assert PlayerChallenges.kill_credit(999_999_999, 10) == 1
    # 258 "Ancient Eldan Chest": difficulty 0, no XpMultiplier of its own.
    assert PlayerChallenges.kill_credit(258, 10) == 1
    # 46412 "Dunbeak Shrieker": a critter (archetype 3), XpMultiplier 0.
    assert BezgelorWorld.CreatureProperties.property(46_412, 10, 131) == 0.0
    assert PlayerChallenges.kill_credit(46_412, 10) == 1
  end

  test "with :challenge_kill_weights false every kill counts 1" do
    Application.put_env(:bezgelor_world, :challenge_kill_weights, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :challenge_kill_weights) end)
    assert PlayerChallenges.kill_credit(@barbtail, 20) == 1
  end

  test "a Superior and a Grunt take Buzz Off past bronze; the HUD percentage is rounded down" do
    s = running(@buzz_off)

    {s, out} = kill(s, @barbtail, [@buzz_off_tg], 3.5)
    assert s.active[@buzz_off].count == 3.5
    assert s.active[@buzz_off].tier == 0
    # 3.5 of a final 8: 43 (the client draws 85% of bronze from it).
    assert completion(out) == [43]

    {s, out} = kill(s, @spiderbot, [@buzz_off_tg], 1.0)
    assert s.active[@buzz_off].count == 4.5
    assert s.active[@buzz_off].tier == 1
    assert {9, 0} in results(out)
    assert completion(out) == [56]
  end

  test "Fodder counts 0.4: five make 2 of Buzz Off's 4" do
    s =
      Enum.reduce(1..5, running(@buzz_off), fn _, s ->
        {s, _} = kill(s, @hatchling, [@buzz_off_tg], 0.4)
        s
      end)

    assert_in_delta s.active[@buzz_off].count, 2.0, 1.0e-9
    assert s.active[@buzz_off].tier == 0
  end

  test "ten Whimwood Swarmers (Fodder, 0.4 each) make exactly 4: Buzz Off's bronze" do
    s =
      Enum.reduce(1..10, running(@buzz_off), fn _, s ->
        {s, _} = kill(s, @swarmer, [@buzz_off_tg], PlayerChallenges.kill_credit(@swarmer, nil))
        s
      end)

    assert s.active[@buzz_off].count == 4.0
    assert s.active[@buzz_off].tier == 1
  end

  test "a Superior then a Minion make 4.1 of a final 10: the HUD percentage is 41" do
    # 178 "Pummel the Pumera": Combat, flag 0x20, TargetGroup 5186, tiers 4/6/10.
    s = running(178)
    {s, _} = kill(s, 0, [5186], 3.5)
    {s, out} = kill(s, 0, [5186], 0.6)
    assert s.active[178].count == 4.1
    assert [oc] = completion(out)
    assert oc == 41
  end

  test "flags 0x20 and 0x80: every kill counts 1, a Challenger in Guardian Crusher too" do
    # 400 "Guardian Crusher": flags 0xa0, TargetGroup 3206 (Grove Guardian 28002), tier 4.
    credit = PlayerChallenges.kill_credit(28_002, nil)
    assert credit == 2.0

    s =
      Enum.reduce(1..3, running(400), fn _, s ->
        {s, _} = kill(s, 28_002, [3206], credit)
        s
      end)

    assert s.active[400].count == 3

    {s, _} = kill(s, 28_002, [3206], credit)
    refute Map.has_key?(s.active, 400)
    assert s.records[400].completion_count == 1
  end

  test "flags 0x20 and 0x80: a Fodder counts 1 in Up in the Air" do
    # 1010 "Up in the Air": flags 0xa0, TargetGroup 8029 (Primal Essence of Air 53069), 10/15/20.
    credit = PlayerChallenges.kill_credit(53_069, nil)
    assert credit == 0.4
    {s, _} = kill(running(1010), 53_069, [8029], credit)
    assert s.active[1010].count == 1
  end

  test "flag 0x80 without 0x20 keeps the weight: a Challenger counts 2 in Subvert the Scientists" do
    # 211 "Subvert the Scientists": flag 0x80, TargetGroup 2275 (Snowshadow Scientist 19900), 7/12/24.
    {s, _} = kill(running(211), 19_900, [2275], PlayerChallenges.kill_credit(19_900, nil))
    assert s.active[211].count == 2.0
  end

  test "where the HUD draws CurrentCount a kill adds at least 1" do
    # 375 "Weed Whacker": flags 0x180, TargetGroup 3037 (Wildroot Celery 27219, Fodder), 6/12/24.
    {s, _} = kill(running(375), 27_219, [3037], PlayerChallenges.kill_credit(27_219, nil))
    assert s.active[375].count == 1

    # 1023 "IMBUEMENT: Highland Beef": flag 0x10, TargetGroup 8154 (Highland Calf 31583, Minion),
    # a goal of 1: one calf completes it.
    credit = PlayerChallenges.kill_credit(31_583, nil)
    assert credit == 0.6
    {s, _} = kill(running(1023), 31_583, [8154], credit)
    refute Map.has_key?(s.active, 1023)
    assert s.records[1023].completion_count == 1

    # A heavier kill keeps its weight: a Superior is 3.5 of Weed Whacker's 6.
    {s, _} = kill(running(375), 0, [3037], 3.5)
    assert s.active[375].count == 3.5
  end

  test "a time-tiered Combat challenge counts a kill as 1" do
    # 244: Combat, flag 0x08 (time-tiered), TargetGroup 2494, goal 10000.
    {s, _} = kill(running(244), 0, [2494], 0.4)
    assert s.active[244].count == 1
  end

  test "a challenge of another type counts the kill as 1" do
    s = running(@feathers)
    {s, _} = kill(s, @barbtail, [@feathers_pane], 3.5)
    assert s.active[@feathers].count == 1
  end
end
