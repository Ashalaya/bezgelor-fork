defmodule BezgelorWorld.Script.PlaceTiltTest do
  @moduledoc """
  `/c place nudge pitch|roll` tips a unit and the tilt stays through the other words (`nudge x`, `nudge yaw`);
  `/c place state <n>` moves nothing. The unit's own rotation and position are read back from the zone after each
  word, so the test measures where the unit stands, not what the reply says.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Commands

  @at {4157.45, -744.21, -5536.05}

  setup do
    zone = start_zone()
    {world_id, _instance} = zone
    player = enter(zone, connection(), position: @at, id: 9_118)
    {:ok, guid} = Instance.spawn_creature(zone, 1, @at)
    Instance.set_target(zone, player, guid)

    # (the placings are noted in .tmp/places/world-<id>.json of the working directory, or the temporary directory)
    on_exit(fn ->
      for dir <- [Path.join(File.cwd!(), ".tmp/places"), System.tmp_dir!()],
          do: File.rm(Path.join(dir, "world-#{world_id}.json"))
    end)

    {:ok, zone: zone, player: player, guid: guid}
  end

  defp entity(zone, guid), do: Instance.get_creature(zone, guid).entity
  defp degrees(radians), do: radians * 180 / :math.pi()

  test "pitch and roll tip the unit by degrees, and the reply names the tilt", %{zone: zone, player: player, guid: guid} do
    assert Commands.place(["nudge", "yaw", "90"], zone, player) =~ "yaw 90.0"
    assert Commands.place(["nudge", "pitch", "-40"], zone, player) =~ "pitch -40.0"
    assert Commands.place(["nudge", "roll", "30"], zone, player) =~ "roll 30.0"

    {yaw, pitch, roll} = entity(zone, guid).rotation
    assert_in_delta degrees(yaw), 90.0, 0.01
    assert_in_delta degrees(pitch), -40.0, 0.01
    assert_in_delta degrees(roll), 30.0, 0.01
  end

  test "a tipped unit keeps its pitch and roll when it is moved or turned", %{zone: zone, player: player, guid: guid} do
    {x, _y, _z} = @at

    Commands.place(["nudge", "pitch", "25"], zone, player)
    Commands.place(["nudge", "x", "3"], zone, player)
    Commands.place(["nudge", "yaw", "10"], zone, player)

    {yaw, pitch, roll} = entity(zone, guid).rotation
    assert_in_delta degrees(pitch), 25.0, 0.01
    assert_in_delta degrees(yaw), 10.0, 0.01
    assert_in_delta roll, 0.0, 0.0001
    {nx, _, _} = entity(zone, guid).position
    assert_in_delta nx, x + 3.0, 0.01
  end

  test "state answers with the unit and moves nothing", %{zone: zone, player: player, guid: guid} do
    Commands.place(["nudge", "pitch", "25"], zone, player)
    before = entity(zone, guid)

    assert Commands.place(["state", "7"], zone, player) =~ "Creature 1"
    assert %{position: position, rotation: rotation} = entity(zone, guid)
    assert position == before.position
    assert rotation == before.rotation
  end

  test "a state outside 0..255 is the usage", %{zone: zone, player: player} do
    assert Commands.place(["state", "300"], zone, player) =~ "Usage: /c place"
    assert Commands.place(["state", "x"], zone, player) =~ "Usage: /c place"
  end
end
