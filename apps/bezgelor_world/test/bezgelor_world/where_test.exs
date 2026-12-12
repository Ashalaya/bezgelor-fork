defmodule BezgelorWorld.WhereTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Where

  test "the line gives the position to three decimals, the world, the zone and the teleport form" do
    line = Where.format(22, 4380, {-3381.194, -1032.306, -1721.921}, 1)

    assert line =~ "x -3381.194 y -1032.306 z -1721.921"
    assert line =~ "world 22 | zone 4380 | instance 1"
    assert line =~ "/c teleport coordinates -3381.194 -1032.306 -1721.921 22"
  end

  test "whole numbers and an unknown zone are shown as numbers and as unknown" do
    line = Where.format(51, :unknown, {4943, -1224, -4257}, 2)

    assert line =~ "x 4943.000 y -1224.000 z -4257.000"
    assert line =~ "zone unknown"
  end
end
