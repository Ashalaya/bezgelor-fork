defmodule BezgelorWorld.GrimSlavePensTest do
  @moduledoc """
  The Grim Slave Pens of Breakout (4741, Algoroc, Grim Valley; GitHub #2161): the pens stood empty. No capture has
  the Captured Grim Slaves (Creature2 17376-17381); `designed_scenery.json` stands eight of them where the Jabbithole
  archive's users saw them, two, two and four in the three pens.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DesignedSpawns

  @slaves 17_376..17_381
  @pens [{4350.0, -3347.0}, {4466.0, -3335.0}, {4521.0, -3390.0}]

  test "each pen holds Captured Grim Slaves, friendly to everyone" do
    slaves = for s <- DesignedSpawns.for_world(51), s.creature_id in @slaves, do: s
    assert length(slaves) == 8

    for {px, pz} <- @pens do
      assert Enum.any?(slaves, fn %{position: [x, _y, z]} -> :math.sqrt((x - px) ** 2 + (z - pz) ** 2) < 10 end)
    end

    assert Enum.all?(slaves, &(&1.faction1 == 219 and &1.faction2 == 219))
  end
end
