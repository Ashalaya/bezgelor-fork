defmodule BezgelorCore.ChallengeBagsTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorCore.ChallengeBags

  defp roll(id, value), do: ChallengeBags.roll(ChallengeBags.rule(id), fn -> value end)

  test "each crafting draw picks its own quality and family and repeated items stack" do
    # Five draws: good ore, excellent leather, superb cloth, good ore, excellent ore.
    values = [1.0, 0.699, 0.0, 0.70, 0.5, 0.95, 1.0, 0.0, 0.0, 0.949, 0.0]
    source = start_supervised!({Agent, fn -> values end})
    rand = fn -> Agent.get_and_update(source, fn [h | t] -> {h, t} end) end

    assert ChallengeBags.roll(ChallengeBags.rule(84_758), rand) ==
             [{81_821, 2}, {81_822, 1}, {81_825, 1}, {81_829, 1}]
  end

  test "hoards give one or two of one rare material, equally split across three families" do
    for {id, rare} <- [
          {84_698, 81_823},
          {84_722, 81_832},
          {84_726, 81_841},
          {84_734, 81_850},
          {84_738, 81_859}
        ] do
      assert roll(id, 0.0) == [{rare, 1}]
      assert roll(id, 0.4) == [{rare + 3, 1}]
      assert roll(id, 0.6) == [{rare + 3, 2}]
      assert roll(id, 1.0) == [{rare + 6, 2}]
    end
  end

  test "runecrafting counts cap at each tier's maximum and Fusion starts at Greater" do
    for {signs, i} <- Enum.with_index([4, 5, 6, 8, 10, 12]) do
      sign = if i < 2, do: 78_094, else: 78_095
      assert Enum.sort(roll(83_755 + i, 1.0)) == [{sign, signs}, {78_096 + i, i + 3}]
    end
  end

  test "each cache can give every rune in its tier, including both Fusion blocks" do
    for {id, ranges} <- [
          {84_699, [78_240..78_255]},
          {84_727, [80_982..80_990, 81_204..81_208]},
          {84_735, [80_991..81_009, 81_209..81_213]},
          {84_739, [81_010..81_036, 81_214..81_219]}
        ] do
      pool = for range <- ranges, rune <- range, do: rune

      for {rune, i} <- Enum.with_index(pool) do
        assert roll(id, (i + 0.5) / length(pool)) == [{rune, 1}]
      end
    end
  end

  test "the Normal Rune Cache, duplicate Novice bag and ordinary supply bags keep their old rules" do
    for id <- [84_723, 85_077, 14_695], do: refute(ChallengeBags.rule(id))
  end
end
