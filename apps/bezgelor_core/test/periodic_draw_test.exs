defmodule BezgelorCore.PeriodicDrawTest do
  use ExUnit.Case, async: true

  alias BezgelorCore.PeriodicDraw

  # PeriodicQuestGroup 50, 53 and 54: the Contract Board's tiers (client tables). 9943, the tenth quest of group 50,
  # has no repeat period and takes no part.
  @pvp_excellent [9886, 9887, 9888, 9889, 9942, 9944, 9945, 9946, 10563]
  @excellent [
    9890,
    9894,
    9895,
    9911,
    9913,
    9914,
    9935,
    9938,
    9939,
    9940,
    9948,
    9951,
    10104,
    10105,
    10106
  ]
  @superb [9891, 9892, 9893, 9910, 9929, 9953, 10107, 10134, 10135]

  test "the generator is MT19937: the published first number of its default seed" do
    assert PeriodicDraw.first_number(5489) == 3_499_211_612
    assert PeriodicDraw.first_number(5489 + 0x1_0000_0000) == 3_499_211_612
  end

  # The weights are Quest2 periodicQuestWeight (1 for each of the 231 periodic quests in the client's table) and the
  # offer counts PeriodicQuestGroup periodicQuestsOffered: group 50 offers 3, 53 offers 3, 54 offers 1, 88 and 90 offer
  # 1, 89 and 91 offer 2. Checked against the client's tables (PeriodicQuestGroup.tbl, quests.json) when this was written.
  test "the seed 0 draws the contracts players asked for while every day had that seed" do
    assert Enum.sort(draw(53, 3, @excellent, 0)) == [9894, 9935, 10_106]
    assert draw(54, 1, @superb, 0) == [9891]
    assert Enum.sort(draw(50, 3, @pvp_excellent, 0)) == [9942, 9945, 9946]
  end

  # PeriodicQuestGroup 88 and 89 (Exile), 90 and 91 (Dominion).
  test "the seed 0 draws three Winterfest dailies a side" do
    assert draw(88, 1, [9758, 10_035], 0) == [9758]
    assert Enum.sort(draw(89, 2, [10_415, 10_417, 10_432, 10_448], 0)) == [10_415, 10_417]
    assert draw(90, 1, [9759, 10_034], 0) == [9759]
    assert Enum.sort(draw(91, 2, [10_414, 10_416, 10_418, 10_447], 0)) == [10_418, 10_447]
  end

  test "a group offers as many different quests as it says, and all of them when it has no more" do
    for seed <- [0, 1, 669_174_755, 0xFFFF_FFFF] do
      drawn = draw(53, 3, @excellent, seed)
      assert length(Enum.uniq(drawn)) == 3
      assert drawn -- @excellent == []
    end

    # 4294967295 is the tables' "all of them".
    assert Enum.sort(draw(52, 0xFFFF_FFFF, [9880, 9881, 9883], 7)) == [9880, 9881, 9883]
    assert draw(88, 1, [], 7) == []
  end

  test "another seed draws another selection, and over many every quest comes up" do
    seen =
      for seed <- 1..200, id <- draw(53, 3, @excellent, seed * 7_919), into: MapSet.new(), do: id

    assert seen == MapSet.new(@excellent)
  end

  test "a heavier quest is drawn more often" do
    heavy = Enum.count(1..400, &(PeriodicDraw.draw(1, 1, [{1, 1}, {2, 9}], &1 * 7_919) == [2]))
    assert heavy in 320..390
  end

  defp draw(group, offer, ids, seed),
    do: PeriodicDraw.draw(group, offer, Enum.map(ids, &{&1, 1}), seed)
end
