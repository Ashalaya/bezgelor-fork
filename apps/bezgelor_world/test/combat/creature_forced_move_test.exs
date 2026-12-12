defmodule BezgelorWorld.Combat.CreatureForcedMoveTest do
  @moduledoc """
  A creature's own ForcedMove row moves it, as a player's does (`Zone.Instance`
  `perform_creature_actions/3`): Pounce (48891) is a ForcedMove of kind 9 on the caster,
  which `Spell.SupportEffects` sends to 1.5 m short of its primary target.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 60_000

  @pos {1000.0, 10.0, 1000.0}
  # Pounce: 0.5 s cast, ForcedMove kind 9 on the caster (to its target).
  @pounce 48891

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp distance({x, _, z}, {px, _, pz}), do: :math.sqrt((x - px) * (x - px) + (z - pz) * (z - pz))

  test "a creature's Pounce moves it to 1.5 m short of its target", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 2, position: @pos, yaw: yaw, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, 4.0), health: 100_000)
    :ok = Instance.update_creature(ctx.zone, creature, &Map.put(&1, :attack_override, @pounce))
    Instance.creature_enter_combat(ctx.zone, creature, player)

    eventually(
      fn -> abs(distance(creature(ctx.zone, creature).entity.position, @pos) - 1.5) < 0.05 end,
      5_000,
      "the creature's Pounce didn't move it to its target"
    )

    assert_consistent(ctx.zone)
  end
end
