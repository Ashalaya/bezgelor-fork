defmodule BezgelorWorld.Spell.VoidSlipTest do
  @moduledoc """
  GitHub #1989 (report 2559): Void Slip ("Transition into the Void for 3.5 s. Removes all CC effects and drops
  the caster from any creature threat lists") drew its golden ring and nothing else. Its ChangePlane row (133,
  dataBits00 4, the Void) now drops the caster from every creature's threat list, and no creature starts a
  fight with it while it lasts (designed; docs/design/designed-values.md).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.AuraEffects
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @pos {1000.0, 10.0, 1000.0}
  @spellslinger 7
  # Void Slip, tier 1.
  @void_slip 58_428

  @moduletag timeout: 60_000

  setup do
    world_id = 942_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Void"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  defp in_combat?(zone, guid), do: MapSet.member?(zone_state(zone).players_in_combat, guid)

  defp on_list?(zone, creature, guid),
    do: Map.has_key?(creature(zone, creature).ai.threat_table, guid)

  test "only the timed rows into the Void count" do
    rows = BezgelorData.Store.get_spell4_effects(@void_slip)
    assert [row] = Enum.filter(rows, &(&1.effectType == 133))
    assert AuraEffects.void_row?(row)
    # "[Dungeon] Generic - Add Boss to Void" (79236): plane 5, no duration.
    [boss] = Enum.filter(BezgelorData.Store.get_spell4_effects(79_236), &(&1.effectType == 133))
    refute AuraEffects.void_row?(boss)
  end

  test "Void Slip takes the caster out of the fight and keeps it out while it lasts", ctx do
    player =
      enter_player(ctx.zone, 1, class: @spellslinger, level: 12, position: @pos, health: 100_000)

    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 5.0), health: 1_000_000, level: 12)
    Instance.creature_enter_combat(ctx.zone, creature, player)
    eventually(fn -> in_combat?(ctx.zone, player) end)
    assert on_list?(ctx.zone, creature, player)

    cast(ctx.zone, player, {:spell4, @void_slip}, 0)

    eventually(
      fn -> not on_list?(ctx.zone, creature, player) end,
      3_000,
      "still on the threat list"
    )

    eventually(fn -> not in_combat?(ctx.zone, player) end, 3_000, "still in combat")

    # The creature stands 5 m away and would pull the player again: not while the Void lasts.
    Process.sleep(1_500)
    refute in_combat?(ctx.zone, player)
    refute on_list?(ctx.zone, creature, player)
  end
end
