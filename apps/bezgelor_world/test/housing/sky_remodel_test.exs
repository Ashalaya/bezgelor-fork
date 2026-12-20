defmodule BezgelorWorld.Housing.SkyRemodelTest do
  @moduledoc """
  The Sky Remodel (item 85125) and the sky it unlocks (HousingWallpaperInfo 205, worldSkyId 727).

  Using the item consumes it and must complete achievement 6873 (its checklist row 10416
  names the item, type 80 "item consumed"). The sky's own prerequisite (43891,
  `prerequisiteIdUnlock`) is that achievement, so a remodel to the sky is refused until the
  item has been used, and accepted after.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Housing.Rules
  alias BezgelorWorld.Progress.{Achievements, Engine}

  @now ~U[2026-12-19 12:00:00Z]
  @sky_remodel 85_125
  @sky_achievement 6873
  @sky 205

  defp state do
    Engine.new(
      1,
      "Tester",
      %{level: 50, race: 1, class: 1, faction_id: 167, active_path: 0, world_id: 426},
      %{achievements: [], titles: [], active_title: 0, reputations: %{}}
    )
  end

  describe "using the Sky Remodel" do
    test "completes achievement 6873" do
      state = elem(Engine.handle(state(), {:item_consumed, @sky_remodel}, @now), 0)

      assert Achievements.completed?(state.achievements, @sky_achievement)
    end

    test "the use is an event the engine counts" do
      assert Engine.probes({:item_consumed, @sky_remodel}) == [
               {:item_consume, @sky_remodel, 0, 1}
             ]
    end
  end

  describe "remodel to the sky it unlocks" do
    @residence %{id: 9, sky_wallpaper_id: 0, unlocked_wallpapers: []}

    test "is refused to a character who has not used the Sky Remodel" do
      facts = %{achievements: MapSet.new(), achievement_data: %{}, titles: MapSet.new()}

      assert Rules.remodel(@residence, %{sky: @sky}, facts) == {:error, :locked}
    end

    test "is granted once achievement 6873 is completed" do
      facts = %{
        achievements: MapSet.new([@sky_achievement]),
        achievement_data: %{},
        titles: MapSet.new()
      }

      assert {:ok, %{sky_wallpaper_id: @sky}, _prices} =
               Rules.remodel(@residence, %{sky: @sky}, facts)
    end

    test "without facts the rule is not read (remodel/2 keeps its contract)" do
      assert {:ok, %{sky_wallpaper_id: @sky}, _} = Rules.remodel(@residence, %{sky: @sky})
    end
  end
end
