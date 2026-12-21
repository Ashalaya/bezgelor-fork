defmodule BezgelorWorld.LiveEvents.MallLevelStatsTest do
  @moduledoc """
  The stat block of a boosted player beside a real level 50's, per class, from the same quest gear
  (`BezgelorWorld.EncounterSim.Kit`): the level and gear part only (`PlayerProperties.for_character`,
  before any aura or buff). A measurement, skipped unless LV_RUN=1 (it prints, it does not check).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.EncounterSim.Kit
  alias BezgelorWorld.Spell.PlayerProperties

  @moduletag skip: System.get_env("LV_RUN") != "1"

  @classes [1, 2, 3, 4, 5, 7]

  test "stats: boosted level 10, 25, 35 against a real level 50, per class" do
    for class <- @classes do
      gear50 = Kit.gear(class, 50, :quest)

      real50 =
        PlayerProperties.for_character(%{level: 50, class: class, equipped: gear50}, gear50, 50)

      IO.puts(
        "STATS class=#{class} real=50 props=#{inspect(Enum.sort(real50), limit: :infinity)}"
      )

      for level <- [10, 15, 25, 35] do
        gear = Kit.gear(class, level, :quest)
        # A boosted player: its own level's items, their power scaled to level 50 (variant b).
        boosted =
          PlayerProperties.for_character(%{level: level, class: class, equipped: gear}, gear, 50)

        IO.puts(
          "STATS class=#{class} boosted_from=#{level} props=#{inspect(Enum.sort(boosted), limit: :infinity)}"
        )
      end
    end
  end
end
