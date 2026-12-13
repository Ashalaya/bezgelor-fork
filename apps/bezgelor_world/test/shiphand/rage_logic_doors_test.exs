defmodule BezgelorWorld.Shiphand.RageLogicDoorsTest do
  @moduledoc """
  Issue 1251: in Rage Logic (world 1627) "doors in the expedition do not open", on the bridge of the Positron.
  Report 1903 was filed at (1128.3, 22.0, -1791.0), 2.8 m from the bridge's door.

  Map/ShiphandRageLogic places seven PRP_Shiphand_Door_000 props: six on the Positron, between the bridge (the
  start, WorldLocation2 24958) and the speeder bay of objective 781 (WorldLocation2 24890), the bridge's own door
  1351900 among them, and one on the asteroid, 2617564, 10.8 m from the anchor 36417 of objective 786, the way into
  the Ragebot factory. The client keeps a door prop shut until a door unit bound to it (ActivePropId) says open, and
  the instance spawned none. The mission has no door Creature2 of its own; Creature2 22494 (Infestation's "Shiphand
  Door", CreationTypeEnum 4, display 24764, the prop's model, with no animation prerequisite) stands in.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.RageLogic

  @door 22_494
  @doors [
    {1_351_900, {1129.9, 22.54, -1788.82}},
    {1_350_561, {1151.69, 6.24, -1788.78}},
    {1_351_896, {1168.19, 22.54, -1788.74}},
    {1_351_895, {1247.78, 12.11, -1836.85}},
    {1_350_551, {1247.78, 12.11, -1740.14}},
    {1_350_565, {1321.56, 22.25, -1889.97}},
    {2_617_564, {207.06, -756.1, -114.55}},
    # The Positron's layout (STR_ShipHands_006, placed as 1350125) has door props of its own: (prop << 32) | placement.
    {13 * 4_294_967_296 + 1_350_125, {1247.7, 11.77, -1704.03}},
    {14 * 4_294_967_296 + 1_350_125, {1151.53, 6.84, -1788.71}},
    {15 * 4_294_967_296 + 1_350_125, {1321.56, 21.91, -1889.96}}
  ]

  defp rage_logic do
    start_zone(
      world_id: 1627,
      instance_id: 895_000 + System.unique_integer([:positive]),
      instance: %{kind: :expedition, owner: {:solo, 1}},
      scripts: [{:map, :all, RageLogic, nil}, {:public_event, [214], RageLogic.Event, nil}]
    )
  end

  test "issue 1251: each door of the map stands bound to its prop, a door, open from the start" do
    zone = rage_logic()

    for {prop, at} <- @doors do
      # (two of the layout's doors stand within 0.7 m of the map's: the one nearest the prop is its unit)
      assert [door | _] =
               creatures_of(zone, @door, at, 1.0) |> Enum.sort_by(&dist(&1.entity.position, at)),
             "no door on prop #{prop}"

      create = ServerEntityCreate.from_creature(door)
      assert create.active_prop_id == prop
      assert create.entity_type == 4

      assert {12, 2, 4} in create.stats,
             "the door on #{prop} is not open: #{inspect(create.stats)}"
    end
  end

  defp dist({x, y, z}, {a, b, c}), do: :math.sqrt((x - a) ** 2 + (y - b) ** 2 + (z - c) ** 2)

  test "control: the three speeders still stand in the bay" do
    zone = rage_logic()

    for id <- [32_249, 43_809, 43_810] do
      assert [_] = creatures_of(zone, id, {1250.7, 9.1, -1789.1}, 10.0)
    end
  end
end
