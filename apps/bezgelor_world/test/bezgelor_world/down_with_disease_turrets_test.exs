defmodule BezgelorWorld.DownWithDiseaseTurretsTest do
  @moduledoc """
  "Down with Disease" (7756, Wilderrun, Twilight Grove): objective 18040 (type 14, count 3) activates TargetGroup 8936,
  whose only member is Creature2 59018 "Wilderrun - Tract 2 - Q7756 - Turret Location - Quest Activate" (spell4IdActivate00
  1817, questAnimStateId 7756). Report 667 (build ae49b2155): "There is nothing to click to place the turrets"; the player
  stood at (2454.5, -775.1, -4361.6), on the objective's marker WorldLocation2 45016.

  No spawn of 59018 was captured. The designed spawns that put three of them on that marker came after the report's build
  (0ba3c3c04, quests up to level 50 get their units).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @wilderrun 22
  @turret_location 59_018
  @reporter_667 [2454.5, -775.1, -4361.6]

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  test "report 667: three turret locations stand by the place the player stood" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@wilderrun)
    turrets = for d <- defs, d.creature_id == @turret_location, do: d

    assert length(turrets) == 3
    assert Enum.all?(turrets, &(dist(&1.position, @reporter_667) < 15.0))
  end
end
