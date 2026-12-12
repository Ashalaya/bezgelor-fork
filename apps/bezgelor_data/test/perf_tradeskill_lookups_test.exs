defmodule BezgelorData.PerfTradeskillLookupsTest do
  # async: false: call counting is global to the node.
  use ExUnit.Case, async: false

  alias BezgelorData.{Store, Tradeskills}

  test "tiers, materials, rewards and bonuses are what a pass over the table gives" do
    tiers = Store.list(:tradeskill_tiers)

    for id <- [0, 999 | Enum.map(Tradeskills.tradeskills(), & &1.id)] do
      expected = tiers |> Enum.filter(&(&1.tradeSkillId == id)) |> Enum.sort_by(& &1.tier)
      assert Tradeskills.tiers(id) == expected
      for n <- 0..6, do: assert(Tradeskills.tier(id, n) == Enum.find(expected, &(&1.tier == n)))
    end

    materials = Store.list(:tradeskill_materials)

    for id <- [1, 999_999_999 | Enum.map(materials, & &1.item2IdStatRevolution)], id > 0 do
      assert Tradeskills.material_for_item(id) ==
               Enum.find(materials, &(&1.item2IdStatRevolution == id))
    end

    assert Tradeskills.material_for_item(0) == nil
    assert Tradeskills.material_for_item(nil) == nil

    rewards = Store.list(:tradeskill_achievement_rewards)
    assert length(rewards) > 100

    for id <- [0, 999_999_999 | Enum.map(rewards, & &1.achievementId)] do
      expected =
        with %{} = r <- Enum.find(rewards, &(&1.achievementId == id)),
             {:ok, %{achievementCategoryId: category}} <- Store.get(:achievements, id) do
          %{
            talent_points: r.talentPoints,
            schematics:
              for(i <- 0..7, s = Map.get(r, :"tradeSkillSchematicId0#{i}", 0), s != 0, do: s),
            tradeskill_id: category_tradeskill(tiers, category)
          }
        else
          _ -> nil
        end

      assert Tradeskills.achievement_reward(id) == expected
    end

    bonuses = Store.list(:tradeskill_bonuses)

    for id <- [0, 999_999_999 | Enum.map(bonuses, & &1.achievementId)] do
      assert Tradeskills.achievement_bonuses(id) ==
               for(b <- bonuses, b.achievementId == id, do: b.id)
    end
  end

  defp category_tradeskill(_tiers, 0), do: nil

  defp category_tradeskill(tiers, category) do
    case Enum.find(tiers, &(&1.achievementCategoryId == category)) do
      %{tradeSkillId: ts} ->
        ts

      nil ->
        Enum.find_value(
          Tradeskills.tradeskills(),
          &(&1.achievementCategoryId == category && &1.id)
        )
    end
  end

  test "looking one up lists no table once the lookups are built" do
    run = fn ->
      Tradeskills.tiers(1)
      Tradeskills.tier(1, 1)
      Tradeskills.material_for_item(1)
      Tradeskills.achievement_reward(1)
      Tradeskills.achievement_bonuses(1)
    end

    run.()
    mfa = {Store, :list, 1}
    :erlang.trace_pattern(mfa, true, [:call_count])
    run.()
    {:call_count, calls} = :erlang.trace_info(mfa, :call_count)
    :erlang.trace_pattern(mfa, false, [:call_count])

    assert calls == 0
  end
end
