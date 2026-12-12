defmodule BezgelorWorld.Travel.VehicleRefusalLogTest do
  @moduledoc """
  A refused vehicle boarding says why, at info: a player who cannot get into the Hot Rod to Hycrest
  otherwise leaves nothing in the server's log (the refusal was a debug line).
  """
  use BezgelorWorld.ScriptCase, async: false

  import ExUnit.CaptureLog

  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  @hot_rod 69_943
  @hot_rod_at {-2807.195, -921.7156, -1401.17}

  setup do
    Logger.put_module_level(ZoneInstance, :info)
    on_exit(fn -> Logger.delete_module_level(ZoneInstance) end)
    zone = start_zone(world_id: 22, instance_id: 831_000 + System.unique_integer([:positive]))
    {:ok, zone: zone}
  end

  test "too far from the vehicle, and no such unit, each name their reason", %{zone: zone} do
    assert [hot_rod] = creatures_of(zone, @hot_rod, @hot_rod_at, 1.0)
    {x, y, z} = @hot_rod_at

    guid =
      enter(zone, connection(),
        id: 74_000 + System.unique_integer([:positive]),
        position: {x + 60.0, y, z},
        character: [level: 14],
        health: 1_000
      )

    log =
      capture_log(fn ->
        ZoneInstance.board_vehicle(zone, guid, hot_rod.entity.guid, 3, 0)
        ZoneInstance.board_vehicle(zone, guid, 999_999_999, 3, 0)
        _ = ZoneInstance.info(zone)
      end)

    assert log =~ "can't board #{hot_rod.entity.guid}: out of range"
    assert log =~ "can't board 999999999: no such unit"
  end
end
