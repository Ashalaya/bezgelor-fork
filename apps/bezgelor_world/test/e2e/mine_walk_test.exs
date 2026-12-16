defmodule BezgelorWorld.E2E.MineWalkTest do
  @moduledoc """
  Walk from the chamber side into First Strike Mine and back, use the Strange
  Lever and repeat. One bot stays in the same instance for all four walks.

  From apps/bezgelor_world, set MINE_WALK_DIR to an empty directory and run
  `mix test test/e2e/mine_walk_test.exs`. Check the resulting walks.json with
  `tools/traversal/check_walk.py --index <index> mine-day-one <file>`.
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.DayOne.Walk
  import BezgelorWorld.ScriptCase, only: [creatures_of: 4]

  alias BezgelorWorld.DayOne.Bot
  alias BezgelorWorld.TestHelpers
  alias BezgelorWorld.Zone.{Instance, ReachLog}

  @moduletag :mine_walk
  @moduletag timeout: 600_000

  if System.get_env("MINE_WALK_DIR") in [nil, ""] do
    @moduletag skip: "set MINE_WALK_DIR to export both round trips"
  end

  @world 51
  @door 17_462
  @prop 884_629
  @lever 20_371
  @door_at {3928.715, -1030.101, -3845.225}
  @lever_at {3917.497, -1042.901, -3851.123}

  # Floor heights from tools/traversal/mine.py. Only the initial coordinate
  # teleport rounds to centimetres. Both return walks use the full height.
  @placement {3920.0, -1044.88, -3850.0}
  @mine {3937.5, -1045.16652311826, -3844.5}
  @chamber {3920.0, -1044.8781627165909, -3850.0}

  setup do
    setup_walk("MINE_WALK_DIR")
  end

  test "the zone accepts both directions with the door shut and open", %{port: port, dir: dir} do
    with_bot(port, @world, fn bot ->
      bot = place(bot, @world, @placement)
      zone = {@world, bot.instance}
      door = {zone, unit(zone, @door, @door_at)}

      {bot, closed_out} = walk(bot, door, @placement, @mine, false)
      {bot, closed_back} = walk(bot, door, @mine, @chamber, false)

      # The zone accepts remote activation. Require the actual positions
      # to be within the client offer radius, without the logging slack.
      lever = unit(zone, @lever, @lever_at)
      lever_at = Instance.get_creature(zone, lever).entity.position
      assert {:ok, player} = Instance.get_entity(zone, bot.guid)
      distance = BezgelorWorld.Interaction.distance(player.position, lever_at)
      assert distance <= ReachLog.reach(:activate, @lever)
      Instance.activate_unit(zone, bot.guid, lever)
      TestHelpers.wait_until(fn -> open?(door) end, 8_000)
      {bot, _} = Bot.sweep_pump(bot, 1_000)

      {bot, open_out} = walk(bot, door, @chamber, @mine, true)
      {_bot, open_back} = walk(bot, door, @mine, @chamber, true)

      trace = %{
        world_id: @world,
        build: 16042,
        active_prop_id: @prop,
        walks: [closed_out, closed_back, open_out, open_back]
      }

      File.write!(Path.join(dir, "walks.json"), JSON.encode!(trace) <> "\n", [:exclusive])
    end)
  end

  defp unit(zone, id, at) do
    assert [%{entity: %{guid: guid}}] = creatures_of(zone, id, at, 3.0)
    guid
  end

  defp open?({zone, guid}) do
    door = Instance.get_creature(zone, guid)
    assert %{guid: ^guid, creature_id: @door} = door.entity
    assert %{entity_type: 4, active_prop_id: @prop} = door.spawn_def
    door[:door_open] == true
  end

  defp walk(bot, {zone, _} = door, from, target, expected) do
    assert {bot.world, bot.instance} == zone
    assert_near(bot.position, from)
    opened = open?(door)
    assert opened == expected

    {bot, positions} = record_walk(bot, [[target]])
    assert_near(hd(positions), from)
    assert open?(door) == opened
    {bot, %{open: opened, positions: Enum.map(positions, &Tuple.to_list/1)}}
  end
end
