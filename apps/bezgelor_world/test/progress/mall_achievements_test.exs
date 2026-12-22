defmodule BezgelorWorld.Progress.MallAchievementsTest do
  @moduledoc """
  The SuperMall's two run achievements, as the client rows give them (`achievements.json`):
  "Mall or Nothing" (6865, 735201, "Complete the SuperMall-in-the-Sky", type 57, objectId 679,
  objectIdAlt 1) and "To Rule the Mall" (6866, 735214, "... with a Gold Medal", type 57, objectId 679,
  objectIdAlt 3). Type 57 counts a public event's completion of at least objectIdAlt, where the
  reward tier is 0 completion, 1 bronze, 2 silver, 3 gold (`BezgelorData.AchievementTypes`). So
  "Mall or Nothing" is earned by any bronze-or-better run and "To Rule the Mall" by a gold one.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.ServerAchievementUpdate
  alias BezgelorWorld.Progress.Engine

  @mall_or_nothing 6865
  @to_rule_the_mall 6866
  @mall 679

  defp character,
    do: %{
      id: 1,
      name: "Runend",
      level: 50,
      race: 1,
      class: 3,
      faction_id: 167,
      active_path: 0,
      world_id: 3094,
      world_zone_id: 0
    }

  defp engine do
    Engine.new(1, "Runend", character(), %{
      achievements: [],
      titles: [],
      active_title: 0,
      reputations: %{}
    })
  end

  defp earned(effects) do
    saved = for {:save_achievements, rows} <- effects, row <- rows, do: row.achievement_id

    sent =
      for {:send, %ServerAchievementUpdate{achievements: rows}} <- effects,
          row <- rows,
          do: row.achievement_id

    Enum.uniq(saved ++ sent)
  end

  defp finish(tier),
    do:
      earned(
        elem(Engine.handle(engine(), {:public_event, @mall, tier}, ~U[2026-12-20 12:00:00Z]), 1)
      )

  test "a bronze run earns \"Mall or Nothing\"" do
    assert @mall_or_nothing in finish(1)
  end

  test "a silver run earns \"Mall or Nothing\" but not \"To Rule the Mall\"" do
    assert @mall_or_nothing in finish(2)
    refute @to_rule_the_mall in finish(2)
  end

  test "a gold run earns both" do
    assert @mall_or_nothing in finish(3)
    assert @to_rule_the_mall in finish(3)
  end

  test "a run with no medal (tier 0) earns neither" do
    refute @mall_or_nothing in finish(0)
    refute @to_rule_the_mall in finish(0)
  end
end
