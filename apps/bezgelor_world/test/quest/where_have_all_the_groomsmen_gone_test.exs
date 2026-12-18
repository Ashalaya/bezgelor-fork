defmodule BezgelorWorld.Quest.WhereHaveAllTheGroomsmenGoneTest do
  @moduledoc """
  Where Have All the Groomsmen Gone? (5539, Whitevale, Softsnow Meadows): GitHub #2370, report 2836 ("only the first
  groomsman is present and works"; the other three belong by the haystacks near the kurg pens, near a snow lopp, and
  with two fallen Granok women).

  "Find $m(creature=24119)" (8307, count 4) names the four Lopp Groomsmen 24119-24122 by its TargetGroup 6249 and marks
  Softsnow Meadows (WorldLocation2 44055, 170 m wide). Each groomsman is also the data of its own hidden step, "Find Lopp
  Groomsman" (8239-8242), whose marker (WorldLocation2 17756-17759, 1 m wide) is his own place, 150 to 330 m from the
  others. The generator put all four on a ring round the wide marker, in one cluster 23 m across away from every one of those
  places; it now places a unit that one other step names alone on that step's point (`named_markers` in
  tools/designed_spawns/generate.py).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns

  @world 51
  # Groomsman => the marker of the hidden step that names him.
  @places %{24_119 => 17_756, 24_120 => 17_757, 24_121 => 17_758, 24_122 => 17_759}

  test "each groomsman stands at the marker of his own hidden step" do
    for {unit, location} <- @places do
      {:ok, m} = Store.get_world_location(location)
      spawns = for s <- DesignedSpawns.for_world(@world), s.creature_id == unit, do: s
      assert [%{position: [x, _y, z]}] = spawns, "groomsman #{unit} has one designed spawn"

      off = :math.sqrt(sq(m.position0 - x) + sq(m.position2 - z))

      # 24120's marker holds a captured Stinky Smell (31782) within a metre, so he stands 3 m aside.
      assert off <= 3.5,
             "groomsman #{unit} stands #{Float.round(off, 1)} m from WorldLocation2 #{location}"
    end
  end

  test "the four stand apart, not in one cluster" do
    positions =
      for {unit, _} <- @places,
          %{creature_id: ^unit, position: [x, _, z]} <- DesignedSpawns.for_world(@world),
          do: {x, z}

    for {a, i} <- Enum.with_index(positions), {b, j} <- Enum.with_index(positions), i < j do
      {ax, az} = a
      {bx, bz} = b
      assert :math.sqrt(sq(ax - bx) + sq(az - bz)) > 50.0
    end
  end

  defp sq(v), do: v * v
end
