defmodule BezgelorWorld.CavernClearingChallengeTest do
  @moduledoc """
  Cavern Clearing (challenge 44, Combat, Algoroc): "Kill yeti in Icemaw Cavern before time runs out", five
  kills, started by a qualifying kill in Coldwater Gulch (flag 0x20, area zone 24). Its `target` is
  TargetGroup 1609, a type 9 group of 16040-16042, three "Discovery - Cave Entrance" units, so no yeti
  kill started it or counted (reports 1563, 1597: "the yeti kill challenge does not update with kills").
  Yeti Extermination's step "Kill Yeti in Icemaw Cavern" (4536, objective 6176) names the same three units
  (group 1584) and counts the Icemaw yetis of TargetGroup 1894 (Alpha 16630, Mauler 16631, Frostclaw
  16632) by design; the challenge takes the same yetis.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Challenge

  @cavern_clearing 44
  @coldwater_gulch 24
  @yetis [16_630, 16_631, 16_632]

  defp kill(cid), do: {:kill, cid, Challenge.creature_groups(cid)}

  test "the challenge is the five-kill Combat challenge of group 1609 in Coldwater Gulch" do
    info = Challenge.info(@cavern_clearing)
    assert info.type == 0
    assert info.target == 1609
    assert info.restriction_zone == @coldwater_gulch
    assert Challenge.goal(info, 0) == 5
  end

  test "an Icemaw yeti belongs to the challenge's target group" do
    for cid <- @yetis do
      assert 1609 in Challenge.creature_groups(cid), "yeti #{cid} is not in group 1609"
    end
  end

  test "a yeti kill in Coldwater Gulch starts the unlocked challenge and each kill counts" do
    {s, _} = Challenge.unlock(%Challenge{}, @cavern_clearing, 0)
    ctx = %{zones: [@coldwater_gulch]}

    {s, _} = Challenge.event(s, kill(16_632), 1_000, ctx)
    assert Challenge.active?(s, @cavern_clearing)
    assert s.active[@cavern_clearing].count == 1

    {s, _} = Challenge.event(s, kill(16_631), 2_000, ctx)
    {s, _} = Challenge.event(s, kill(16_630), 3_000, ctx)
    assert s.active[@cavern_clearing].count == 3
  end

  test "another creature in the gulch neither starts nor counts it" do
    {s, _} = Challenge.unlock(%Challenge{}, @cavern_clearing, 0)
    {s, _} = Challenge.event(s, {:kill, 99_999, []}, 1_000, %{zones: [@coldwater_gulch]})
    refute Challenge.active?(s, @cavern_clearing)
  end
end
