defmodule BezgelorWorld.WhereZoneTest do
  @moduledoc "`/c where` against a running zone: the position of a player who is in it, and nothing for one who is not."
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Where

  setup do
    zone = start_zone(world_id: 22, instance_id: 850_000 + System.unique_integer([:positive]))
    {:ok, zone: zone}
  end

  test "the zone answers with the player's position, and keeps running", %{zone: zone} do
    guid =
      enter(zone, connection(), id: 75_000 + System.unique_integer([:positive]), position: {-1715.598, -923.0801, -1162.788}, character: [level: 19])

    assert {x, y, z} = Instance.player_position(zone, guid)
    assert_in_delta x, -1715.598, 0.01
    assert_in_delta y, -923.0801, 0.01
    assert_in_delta z, -1162.788, 0.01
    assert Process.alive?(GenServer.whereis(Instance.via_tuple(22, elem(zone, 1))))
  end

  test "a guid that is not in the zone has no position", %{zone: zone} do
    assert Instance.player_position(zone, 999_999_999) == nil
  end

  test "the line for a session in the zone holds its position", %{zone: zone} do
    guid =
      enter(zone, connection(), id: 76_000 + System.unique_integer([:positive]), position: {-1715.598, -923.0801, -1162.788}, character: [level: 19])

    line = Where.line(%{world_id: 22, instance_id: elem(zone, 1), entity_guid: guid})
    assert line =~ "x -1715.598"
    assert line =~ "world 22"
    assert line =~ "/c teleport coordinates -1715.598"
  end
end
