defmodule BezgelorWorld.IcemawLoftiteVeinsTest do
  @moduledoc """
  Protostar Pure Loftite Survey (4530, Algoroc): objective 6170 is a checklist of four Pure Loftite Veins
  (16655) in Icemaw Cavern. The capture has one vein, inside the cavern; the three designed top-ups stood on
  a 3 m ring round the objective's map marker (WorldLocation2 20373, radius 1), the cavern's mouth, where
  they blocked the way in (reports 1563, 1597, 2209: "most Pure Loftite objects are stacked at the
  entrance").

  The objective's QuestDirection (791) lists four points in the cavern's sub-zones, WorldLocation2
  12371-12374 (radius 1), and the captured vein stands 0.3 m from the first: they are the veins' places.
  Each vein stands on its own point, none at the mouth.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Zone.Creatures

  @algoroc 51
  @vein 16_655
  # QuestDirection 791, entries 1574-1577: WorldLocation2 12371, 12372, 12373, 12374.
  @points [
    [2869.2, -851.3, -4900.9],
    [2778.5, -853.3, -4942.0],
    [2681.9, -873.8, -4812.5],
    [2593.3, -870.6, -4723.7]
  ]
  # WorldLocation2 20373, objective 6170's map marker at the mouth of the cavern.
  @mouth [2964.4, -815.1, -4964.8]

  defp distance([x1, y1, z1], [x2, y2, z2]),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))

  test "the four veins stand on the four points of the objective's direction, none at the mouth" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)
    veins = Enum.filter(defs, &(&1.creature_id == @vein))

    assert length(veins) == 4

    for v <- veins do
      assert distance(v.position, @mouth) > 50.0,
             "a vein stands #{Float.round(distance(v.position, @mouth), 1)} m from the cavern mouth at #{inspect(v.position)}"
    end

    for p <- @points do
      on = Enum.filter(veins, &(distance(&1.position, p) <= 2.0))
      assert length(on) == 1, "#{length(on)} veins on the point #{inspect(p)}"
    end
  end

  test "the designed veins say they stand on a point of QuestDirection 791" do
    designed = Enum.filter(DesignedSpawns.for_world(@algoroc), &(&1.creature_id == @vein))
    assert length(designed) == 3
    for d <- designed, do: assert(d.label =~ "QuestDirection 791")
  end
end
