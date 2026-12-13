defmodule BezgelorWorld.Spell.LaunchLandingTest do
  @moduledoc """
  Where a launch lands (`Spell.LaunchLanding`), for the XAS Retrofitted Cannon (Creature2 37346, world 51,
  spawn 3339 at 3706.188 -927.624 -3326.493, facing 2.565634). Client test of 2026-12-10, build 4b688530c:
  the player was fired the way it faced, not the way the cannon faces, and landed 33 m inside the
  terrain (y -927.6 where the ground is -895), so it fell through the world (`[Fall]` 113 m to y -1437.7).

  The "xas warp pipe pond - q7618" unit (Creature2 37651, spawn at 3623.4 -947.0 -3192.3) stands 158.7 m ahead
  of the cannon on its facing, in a basin of the terrain.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.LaunchLanding

  @cannon {3706.188, -927.624, -3326.493}
  @yaw 2.565634

  defp launch(overrides \\ %{}) do
    Map.merge(%{from: @cannon, yaw: @yaw, distance: 200.0, unit: 37_346}, overrides)
  end

  test "the cannon lands its flight at the pond unit, 158.7 m along the cannon's facing" do
    {x, _y, z} = LaunchLanding.resolve(51, launch(), fn _x, _z -> nil end)
    assert_in_delta x, 3623.4, 0.5
    assert_in_delta z, -3192.3, 0.5
  end

  test "the landing is on the terrain: its height at the point, else the pond unit's own" do
    {x, y, z} = LaunchLanding.resolve(51, launch(), fn _x, _z -> -950.25 end)
    assert y == -950.25
    assert_in_delta x, 3623.4, 0.5
    assert_in_delta z, -3192.3, 0.5

    {_x, y, _z} = LaunchLanding.resolve(51, launch(), fn _x, _z -> nil end)
    assert_in_delta y, -947.0, 0.5
  end

  test "a unit with no landing unit lands `distance` along the facing, on the terrain" do
    {x, y, z} = LaunchLanding.resolve(51, launch(%{unit: 1}), fn _x, _z -> -940.0 end)
    assert_in_delta x, 3706.188 - :math.sin(@yaw) * 200.0, 0.01
    assert_in_delta z, -3326.493 - :math.cos(@yaw) * 200.0, 0.01
    assert y == -940.0
  end

  test "without terrain the height of the take-off stays" do
    {_x, y, _z} = LaunchLanding.resolve(51, launch(%{unit: 1}), fn _x, _z -> nil end)
    assert y == -927.624
  end

  test "a pond unit off the facing, or in another world, is not the landing" do
    {x, _y, _z} = LaunchLanding.resolve(51, launch(%{yaw: @yaw + 1.5}), fn _x, _z -> nil end)
    refute_in_delta_x(x, 3623.4)
    {x, _y, _z} = LaunchLanding.resolve(1, launch(), fn _x, _z -> nil end)
    refute_in_delta_x(x, 3623.4)
  end

  defp refute_in_delta_x(x, other), do: assert(abs(x - other) > 5.0)
end
