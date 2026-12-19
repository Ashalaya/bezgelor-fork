defmodule BezgelorWorld.Scripts.ColdburrowPrisoners do
  @moduledoc """
  The Exile prisoners of Coldburrow Cavern (Northern Wilds, world 426) for "Indigenous Intelligence"
  (quest 3668), objective 4745 "Rescue Exile Prisoners inside Coldburrow Cavern" (count 5).

  Two kinds of prisoner, separate units: the Skeech cocoon, Imprisoned Survivor 14124 (display
  PRP_GoodieBag_Skeetch_YellowGreen_000, TargetGroup 7261, the objective's own target), and the Exile
  sitting free on the ground, Captured Exile Survivor 12487 (male) or 12488 (female) (TargetGroup 1112).
  Both have an activate spell, "Freeing Prisoner" (46773, 48903).

  The NexusForever capture has two cocoons (spawns 491 and 492) and no Exile. The Jabbithole archive
  (retail sightings, creatures 841, 27694 and 27689, Coldburrow Cavern) saw prisoners at eighteen spots;
  its names do not tell a cocoon from an Exile. A community tester, 2026-12-11 (retail): there were
  five free Exiles, three by the Coldburrow Xenobreeder and two at the fire; every other prisoner hung in
  a cocoon. The three by the Xenobreeder are the three spots 4-8 m from where the archive saw her
  (5052-5064, -711, -5777..-5795); the two at the fire are our reading: the pair at -720 m beside the
  Human Remains (4997, -719, -5716), the only other pair of spots that close together (`free_spots/0`).
  Two of the eighteen are left out (a community tester, 2026-12-11, in the client: "weg"; at 4989.19, -709.30,
  -5758.66 and 4995.69, -710.03, -5762.63), and the cocoon at 5044, -715, -5756 is a free Exile instead,
  where a community tester placed it in the client ("improsened weg, dafür normaler"), and the cocoons at
  5016, -708, -5702 and 4991, -707, -5690 are left out too ("weg"), so `spots/0` has thirteen and there are
  six free Exiles.

  At load the script puts an Exile at each free spot (male and female in turn) and a cocoon at each
  other spot with no captured cocoon within 2 m (`cocoon_spots/0`, 6). Spot heights: the archive's
  whole metres to the metre's middle (x + 0.5, y - 0.5, z - 0.5), as the Whitevale/Ellevar calibration
  of the Farside spawns found. Freeing an Exile counts for 4745 as freeing a cocoon does (`ObjectiveRules`
  `@designed_credit_units`). Designed (docs/design/designed-values.md, "Coldburrow Cavern prisoners").
  """
  use BezgelorWorld.Script, map: [426]

  @cocoon 14_124
  @male 12_487
  @female 12_488

  # Jabbithole coordinates (whole metres, as stored) of the prisoners.
  @raw [
    {4911, -709, -5673},
    {4948, -708, -5677},
    {4965, -705, -5666},
    {4971, -706, -5739},
    {4995, -720, -5722},
    {5002, -720, -5717},
    {5011, -710, -5776},
    {5034, -711, -5676},
    {5041, -717, -5707},
    {5056, -710, -5796},
    {5060, -710, -5794},
    {5062, -711, -5791},
    {5076, -712, -5749}
  ]

  # The free Exiles (Jabbithole whole metres): three by the Xenobreeder, two at the fire.
  @free [{5056, -710, -5796}, {5060, -710, -5794}, {5062, -711, -5791}, {4995, -720, -5722}, {5002, -720, -5717}]

  # The capture's two cocoons (spawns 491, 492).
  @captured [{4965.535, -705.1281, -5666.395}, {4971.736, -706.2438, -5739.497}]
  @same_spot 2.0

  @doc "The thirteen prisoner spots (Jabbithole whole metres to the metre's middle)."
  def spots, do: for({x, y, z} <- @raw, do: {x + 0.5, y - 0.5, z - 0.5})

  # Free Exiles placed in the client (a tester's position command: x y z and the facing in degrees).
  @placed [{{5044.15, -715.31, -5755.46}, -18.44}]

  @doc "The six spots of the free Exiles."
  def free_spots,
    do: for({x, y, z} <- @free, do: {x + 0.5, y - 0.5, z - 0.5}) ++ for({pos, _} <- @placed, do: pos)

  @doc "The facing (radians) of the Exile at free spot `i`: the placed ones' own, else 0."
  def free_yaw(i) do
    case Enum.at(@placed, i - length(@free)) do
      {_, degrees} when i >= length(@free) -> degrees * :math.pi() / 180
      _ -> 0.0
    end
  end

  @doc "The spots that get a cocoon: every other spot with no captured cocoon within 2 m."
  def cocoon_spots,
    do:
      Enum.reject(spots(), fn s ->
        s in free_spots() or Enum.any?(@captured, &(dist(&1, s) <= @same_spot))
      end)

  @doc "The Exile at free spot `i` (0-based): male and female in turn."
  def exile(i), do: if(rem(i, 2) == 0, do: @male, else: @female)

  @impl true
  def on_load(_ctx) do
    exiles =
      for {spot, i} <- Enum.with_index(free_spots()),
          do: {:spawn, exile(i), spot, %{tag: {:exile, i}, yaw: free_yaw(i)}}

    cocoons =
      for {spot, i} <- Enum.with_index(cocoon_spots()),
          do: {:spawn, @cocoon, spot, %{tag: {:cocoon, i}}}

    passive =
      for {_, _, _, %{tag: tag}} <- exiles ++ cocoons,
          do: {:set_flags, {:spawned, tag}, %{passive: true, stationary: true}}

    {exiles ++ cocoons ++ passive, %{}}
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by) + (az - bz) * (az - bz))
end
