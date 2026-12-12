defmodule BezgelorWorld.Tradeskills.TradeskillAchievementsTest do
  @moduledoc """
  The tradeskill achievement types beyond crafted items (35) and tiers (37)
  (#115): crafting counts (76), crafted sets (40), learned schematics (44),
  salvage counts (77) and salvaged items by family and level (33), applied to
  real Achievement.tbl rows through `Progress.Engine`.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Progress.{Achievements, Engine}

  @now ~U[2026-10-12 12:00:00Z]
  @exile 167
  @dominion 166

  defp state(faction \\ @exile) do
    Engine.new(
      1,
      "Tester",
      %{level: 20, race: 1, class: 1, faction_id: faction, active_path: 0, world_id: 426},
      %{achievements: [], titles: [], active_title: 0, reputations: %{}}
    )
  end

  defp handle(state, event), do: elem(Engine.handle(state, event, @now), 0)
  defp done?(state, id), do: Achievements.completed?(state.achievements, id)
  defp have(state, id), do: state.achievements.rows |> Map.get(id, %{data0: 0}) |> Map.fetch!(:data0)

  describe "crafting counts (76)" do
    # 1198: craft 4 of Item2 14079 or 14080 (a count over the checklist, not one bit each)
    test "every craft of a listed item counts, and nothing else does" do
      state = state() |> handle({:craft, 14_079, 1}) |> handle({:craft, 99_999, 5})
      assert have(state, 1198) == 1
      refute done?(state, 1198)

      state = state |> handle({:craft, 14_080, 2})
      assert have(state, 1198) == 3

      state = handle(state, {:craft, 14_079, 3})
      assert done?(state, 1198)
      # capped at the target
      assert have(state, 1198) == 4
    end
  end

  describe "crafted sets (40)" do
    # 1230: craft each of Item2 33213, 33214 and 33215
    test "every piece sets its bit; the set completes with the last" do
      state = state() |> handle({:craft, 33_213, 1}) |> handle({:craft, 33_213, 1}) |> handle({:craft, 33_214, 1})
      refute done?(state, 1230)
      assert handle(state, {:craft, 33_215, 1}) |> done?(1230)
    end
  end

  describe "learned schematics (44)" do
    # 1224: learn each of schematics 2563 ..., Exile only (prerequisite 19)
    test "each schematic learned sets its bit" do
      rows = BezgelorData.Store.get_achievement_checklists(1224)
      schematics = Enum.map(rows, & &1.objectId)
      assert length(schematics) == 4

      state = Enum.reduce(Enum.drop(schematics, 1), state(), &handle(&2, {:schematic_learned, &1}))
      refute done?(state, 1224)
      assert handle(state, {:schematic_learned, hd(schematics)}) |> done?(1224)
    end

    test "the achievement belongs to its faction" do
      rows = BezgelorData.Store.get_achievement_checklists(1224)

      state =
        Enum.reduce(rows, state(@dominion), fn row, acc -> handle(acc, {:schematic_learned, row.objectId}) end)

      refute done?(state, 1224)
    end
  end

  describe "salvage counts (77)" do
    # 1190: salvage 3 of Item2 14069 or 14070
    test "salvaging the listed items counts" do
      state = state() |> handle({:salvage, 14_069, 1}) |> handle({:salvage, 14_070, 1}) |> handle({:salvage, 5, 1})
      assert have(state, 1190) == 2
      assert handle(state, {:salvage, 14_069, 1}) |> done?(1190)
    end
  end

  describe "salvaged items by family and level (33)" do
    # 1158: salvage 6 weapons (Item2Family 2) above level 10, once a Weaponsmith (Prerequisite 8252)
    @weapon 1218
    @armor 14_069

    test "counts the items that meet the objective prerequisite" do
      state = state() |> handle({:tradeskill_tiers, %{1 => 1}})
      state = Enum.reduce(1..5, state, fn _, acc -> handle(acc, {:salvage, @weapon, 1}) end)
      assert have(state, 1158) == 5
      refute done?(state, 1158)

      # armour does not count
      state = handle(state, {:salvage, @armor, 1})
      assert have(state, 1158) == 5

      assert handle(state, {:salvage, @weapon, 1}) |> done?(1158)
    end

    test "the player's own tradeskill tier is a condition" do
      state = Enum.reduce(1..6, state(), fn _, acc -> handle(acc, {:salvage, @weapon, 1}) end)
      assert have(state, 1158) == 0
    end

    test "grants complete a counting achievement without bits" do
      {state, change} = Achievements.grant(state().achievements, 1198, @now)
      assert change.completed?
      assert state.rows[1198].data0 == 4
    end
  end

  describe "tiers the character has (37)" do
    # 2708 "Cooking" ("You became a chef"): TradeskillTier 65, Cooking tier 1. Cooking is given
    # (Rules.granted/1), not learned at a trainer, so only the character's tiers announce it.
    test "a given tradeskill's tier completes its achievement" do
      assert state() |> handle({:tradeskill_tiers, %{2 => 1}}) |> done?(2708)
    end

    # 1470 "Novice Technologist" (tier row 34), 1481 (35, tier 2); 1500 (36, tier 3) not yet
    test "every tier up to the one reached counts, and no higher" do
      state = handle(state(), {:tradeskill_tiers, %{16 => 2}})
      assert done?(state, 1470)
      assert done?(state, 1481)
      refute done?(state, 1500)
    end

    test "the tiers sent again change nothing" do
      state = handle(state(), {:tradeskill_tiers, %{2 => 1}})
      {_state, effects} = Engine.handle(state, {:tradeskill_tiers, %{2 => 1}}, @now)
      assert effects == []
    end
  end
end
