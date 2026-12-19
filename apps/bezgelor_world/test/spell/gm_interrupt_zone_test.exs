defmodule BezgelorWorld.Spell.GmInterruptZoneTest do
  @moduledoc """
  `/c script interrupt`: the GM's target stops its cast as if an interrupt got through its armor. A creature that is
  casting (Dagun Packleader's Gnashing Teeth, as in `InterruptedChannelResumeZoneTest`) has its cast stopped; one
  that is not casting, or no target at all, gets a plain answer.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Script.Commands
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @packleader 24_111
  @gnashing_teeth 34_564

  setup do
    {zone, world_id} = start_zone()
    player = enter_player(zone, 2, position: @pos, health: 1_000_000, level: 20)
    {:ok, zone: zone, world_id: world_id, player: player}
  end

  test "a creature in a cast has it stopped", ctx do
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), creature_id: @packleader, health: 5_000_000, level: 3)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :attack_override, @gnashing_teeth))
    Instance.creature_enter_combat(ctx.zone, guid, ctx.player)
    eventually(fn -> Map.has_key?(creature(ctx.zone, guid), :facing_held) end, 8_000, "never started its channel")

    Instance.set_target(ctx.zone, ctx.player, guid)
    assert Commands.run(["interrupt"], ctx.zone, ctx.player) =~ "interrupted"

    eventually(
      fn -> map_size(zone_state(ctx.zone).creature_casters[guid].pending) == 0 end,
      3_000,
      "the cast was not stopped"
    )
  end

  test "a creature that is not casting says so", ctx do
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), creature_id: @packleader, health: 5_000_000, level: 3)
    Instance.set_target(ctx.zone, ctx.player, guid)

    assert Commands.run(["interrupt"], ctx.zone, ctx.player) == "Your target is not casting anything right now."
  end

  test "no target asks for one", ctx do
    Instance.set_target(ctx.zone, ctx.player, 0)
    assert Commands.run(["interrupt"], ctx.zone, ctx.player) == "Target a creature first."
  end
end
