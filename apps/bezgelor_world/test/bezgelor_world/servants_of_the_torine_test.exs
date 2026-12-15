defmodule BezgelorWorld.ServantsOfTheTorineTest do
  @moduledoc """
  "Servants of the Torine" (6236, Wilderrun, Wildfall Commune). Report 655: with the quest achieved, the high priest
  the player turns it in to was not there. The quest names no receiver creature, only a marker (WorldLocation2 22093).
  The designed spawns give the marker its unit, Creature2 27686 (Wildfall High Shaman), since 0ba3c3c04 (2026-12-02),
  a day after the build the report was filed on.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @wilderrun 22
  @high_shaman 27_686
  # Where the player of report 655 stood.
  @reporter_655 [2646.4, -760.8, -2916.6]

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  test "report 655: the receiver of Servants of the Torine stands where the player waited for it" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@wilderrun)

    near =
      for d <- defs,
          d.creature_id == @high_shaman,
          is_list(d.position),
          dist(d.position, @reporter_655) < 10,
          do: d

    assert [_] = near
  end
end
