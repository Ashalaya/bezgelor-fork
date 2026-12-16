defmodule BezgelorWorld.Scripts.ColdburrowDatacube do
  @moduledoc """
  The datacube of Coldburrow Cavern (Northern Wilds, world 426): "DATACUBE: Decelerated Gestation"
  (Creature2 22286, Datacube 52). The NexusForever capture has no spawn of it (the other three
  Northern Wilds datacubes, 11098, 13354 and 18690, are captured); a community tester, 2026-12-11: it is
  missing.

  Its place is the client's own: Datacube 52's WorldLocation2 47901 (5034.62, -713.30, -5766.74). The
  captured datacubes of the zone stand on their WorldLocation2 to the centimetre. Its facing is left at
  0: the WorldLocation2 facings and the captured rotations follow no rule we could read (18690: facing
  y -0.9947, w 0.1028, captured yaw -0.677). The script spawns it at load.
  """
  use BezgelorWorld.Script, map: [426]

  @datacube 22_286
  @position {5034.6206, -713.3007, -5766.7427}
  @yaw 0.0

  @doc "Where the datacube stands (WorldLocation2 47901) and its yaw (rad)."
  def place, do: {@position, @yaw}

  @impl true
  def on_load(_ctx), do: {[{:spawn, @datacube, @position, %{tag: :datacube, yaw: @yaw}}], %{}}
end
