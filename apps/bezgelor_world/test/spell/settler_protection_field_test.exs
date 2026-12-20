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

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @field 46_399

  setup do
    {zone, world_id} = start_zone()
    player = enter_player(zone, 1, position: @pos, health: 100_000, class: 1, level: 10, faction: 166, report: false)
    {x, y, z} = @pos
    foe = spawn_creature(world_id, {x + 4.0, y, z}, health: 100_000, level: 10)

    # The foe stands and does not strike back, so any loss of the holder's health is the field's.
    :ok =
      Instance.update_creature(zone, foe, fn c ->
        c |> Map.put(:script_flags, %{passive: true, stationary: true}) |> Map.put(:auto_attack, false)
      end)

    {:ok, zone: zone, player: player, foe: foe}
  end

  defp health(zone, guid), do: creature(zone, guid).entity.health

  test "the field hurts a foe round its holder every tick, and not the holder", ctx do
    # The zone sets the player's health from its stats on entry (2,000 at level 10), not the 100,000 asked.
    before = player(ctx.zone, ctx.player).health
    cast(ctx.zone, ctx.player, {:spell4, @field}, ctx.player, 90)

    first = eventually(fn -> (h = health(ctx.zone, ctx.foe)) < 100_000 && h end, 4_000, "no field tick on the foe")
    eventually(fn -> health(ctx.zone, ctx.foe) < first end, 4_000, "the field struck only once")

    assert player(ctx.zone, ctx.player).health == before
  end

  # Its rows have no duration of their own; the depot recasts it every 30 s on the players near it.
  test "the field lasts the depot's 30 s recast and 10 s more, not for good", ctx do
    cast(ctx.zone, ctx.player, {:spell4, @field}, ctx.player, 90)

    field =
      eventually(
        fn ->
          zone_state(ctx.zone).player_info[ctx.player]
          |> Map.get(:auras, %{})
          |> Map.values()
          |> Enum.filter(&(&1.spell4_id == @field))
          |> then(&(&1 != [] && &1))
        end,
        4_000,
        "no field on the holder"
      )

    assert Enum.all?(field, &(&1.duration == 40_000))
  end
end
