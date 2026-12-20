defmodule BezgelorWorld.Spell.SettlerProtectionFieldTest do
  @moduledoc """
  The Settler "Friend or Foe" protection field (improvement 4516 of group 2276, Wilderrun, GitHub
  #2580): 46399 "Protection Aura DOM Buff" is an endless buff on the depot's Dominion players whose
  Damage row (108698, every 1 s, AoE target constraints 352, target prerequisite 19645: not
  Dominion) hurts the units round its holder. It struck once at the cast, and the prerequisite
  left even that hit off, so no unit near the field took damage (playtest, 2026-12-20).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  @pos {1000.0, 10.0, 1000.0}
  @field 46_399

  setup do
    {zone, world_id} = start_zone()
    player = enter_player(zone, 1, position: @pos, health: 100_000, class: 1, level: 10, faction: 166, report: false)
    {x, y, z} = @pos
    # A level 1 foe: the field's hits draw it on the holder, and its blows must stay far below the
    # field's 20 % of the holder's health a tick (parameter type 7, 0.2) to tell the two apart.
    foe = spawn_creature(world_id, {x + 4.0, y, z}, health: 100_000, level: 1)
    {:ok, zone: zone, player: player, foe: foe}
  end

  defp health(zone, guid), do: creature(zone, guid).entity.health

  test "the field hurts a foe round its holder every tick, and not the holder", ctx do
    cast(ctx.zone, ctx.player, {:spell4, @field}, ctx.player, 90)

    first = eventually(fn -> (h = health(ctx.zone, ctx.foe)) < 100_000 && h end, 4_000, "no field tick on the foe")
    eventually(fn -> health(ctx.zone, ctx.foe) < first end, 4_000, "the field struck only once")

    # Two ticks of the field on the holder would have taken 36 % of its health.
    assert player(ctx.zone, ctx.player).health > 90_000
  end
end
