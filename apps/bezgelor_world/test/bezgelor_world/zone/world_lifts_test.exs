defmodule BezgelorWorld.Zone.WorldLiftsTest do
  @moduledoc """
  GitHub #932 (reports 1000, 1015, 1288, 1290, 1418, 1454, 1571, 1574, 1621, 1659): the elevators of Exo-Site N22
  (Celestion) and of the cliff at Algoroc's Eldan Excavation Site were missing. Each is a Platform unit on one of the
  client's own splines (`designed_lifts.json`, `Zone.Lifts`): the Algoroc cars and the N22 lift up towards the silo
  were captured at their spline's end; the N22 approach elevator is our reading of its Creature2 name.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Zone.{Creatures, Lifts}

  @world 51

  # {creature, spline, the capture's parked place or nil}
  @lifts [
    {18_340, 4641, {4420.89, -1106.93, -3966.96}},
    {18_340, 4642, {4398.93, -1060.17, -3987.43}},
    {53_664, 17_245, {2939.4, -890.6, -1914.38}},
    {33_523, 9889, nil}
  ]

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp vec([x, y, z]), do: {x / 1, y / 1, z / 1}

  defp record(spline), do: Enum.find(Lifts.for_world(@world), &(&1["spline"] == spline))

  test "each lift is a Platform unit on its world's spline, placed at the spline's start" do
    for {creature, spline_id, _} <- @lifts do
      r = record(spline_id)
      assert r["creature_id"] == creature
      assert {:ok, row} = BezgelorData.get_creature(creature)
      assert Map.get(row, :creation_type) == 11

      assert {:ok, spline} = Store.get_spline(spline_id)
      assert spline.world_id == @world
      first = spline.nodes |> tl() |> hd()
      assert dist(vec(r["position"]), {first.position0, first.position1, first.position2}) < 0.01

      yaw = 2 * :math.atan2(first.facing1, first.facing3)
      yaw = if yaw > :math.pi(), do: yaw - 2 * :math.pi(), else: yaw
      assert abs(yaw - hd(r["rotation"])) < 0.001
    end
  end

  test "the captured units stand on their spline's path, at one end" do
    for {_, spline_id, {_, _, _} = captured} <- @lifts do
      {:ok, lift} = Lifts.build(0x4000_0001, record(spline_id))
      assert min(dist(lift.bottom, captured), dist(lift.top, captured)) < 3.0
    end
  end

  test "the lifts climb the cliff and the silo: the ends are tens of metres apart in height" do
    for {_, spline_id, _} <- @lifts do
      {:ok, lift} = Lifts.build(0x4000_0001, record(spline_id))
      {_, y0, _} = lift.bottom
      {_, y1, _} = lift.top
      assert abs(y1 - y0) > 30.0
    end
  end

  test "the zone spawns all four as plain Platform units" do
    {:ok, defs, designed} = Creatures.world_spawn_defs(@world)
    lifts = for d <- defs, d[:lift], do: d
    assert length(lifts) == 4

    for d <- lifts do
      assert d in designed
      assert d.entity_type == 11
      assert d.keep_height
      assert d.plain
    end
  end

  test "a player at the foot of the Algoroc cliff calls the car resting at the top, which comes down" do
    {:ok, lift} = Lifts.build(0x4000_0001, record(4642))
    {_, rest_y, _} = lift.bottom
    {_, foot_y, _} = lift.top
    assert rest_y > foot_y + 40

    at_foot = %{1 => lift.top}
    {lift, nil} = Lifts.step(lift, 0, at_foot)
    assert {_lift, {:go, :top}} = Lifts.step(lift, lift.board_ms, at_foot)
  end

  test "a player on the N22 lift at the bottom is carried up 79 m in 20 s" do
    {:ok, lift} = Lifts.build(0x4000_0001, record(17_245))
    assert_in_delta lift.up.cycle_ms, 20_000.0, 50.0
    on_it = %{1 => lift.bottom}
    {lift, nil} = Lifts.step(lift, 0, on_it)
    assert {_lift, {:go, :top}} = Lifts.step(lift, lift.board_ms, on_it)
  end
end
