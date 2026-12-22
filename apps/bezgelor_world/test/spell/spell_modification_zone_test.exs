defmodule BezgelorWorld.Spell.SpellModificationZoneTest do
  @moduledoc """
  ModifySpell in a zone (`Spell.SpellModification`). Neutralize's tooltip: "Each use increases the Suit
  Power cost by 5 for 8s." Each Neutralize puts its debuff (58664, row 140721) on the Stalker
  (`Spell.DesignedLinks`), and the next Neutralize pays 5 more Suit Power for each stack.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  @pos {1000.0, 10.0, 1000.0}
  @neutralize 59_530
  @debuff 58_664

  setup do
    {zone, world_id} = start_zone()

    player =
      enter_player(zone, 1, position: @pos, health: 100_000, class: 5, level: 50, report: false)

    foe = spawn_creature(world_id, ahead(@pos, 0.0, 3.0), health: 1_000_000, level: 50)
    {:ok, zone: zone, player: player, foe: foe}
  end

  defp suit_power(ctx),
    do: get_in(zone_state(ctx.zone).player_info, [ctx.player, :vitals, 8]) || 0

  defp stacks(ctx) do
    zone_state(ctx.zone).player_info[ctx.player]
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.filter(&(&1.spell4_id == @debuff and Map.get(&1, :spell_mod) == 140_721))
    |> Enum.map(&Map.get(&1, :stacks, 1))
    |> Enum.max(fn -> 0 end)
  end

  # The Suit Power a Neutralize takes. Suit Power regenerates, so the cast goes off at full Suit Power
  # (nothing regenerates there) and the lowest value seen soon after is the cost's.
  defp spent(ctx, client_cast_id) do
    eventually(fn -> suit_power(ctx) >= 100 end, 8_000, "Suit Power did not refill")
    cast(ctx.zone, ctx.player, {:spell4, @neutralize}, ctx.foe, client_cast_id)

    lowest =
      Enum.reduce(1..60, 100.0, fn _, low ->
        Process.sleep(5)
        min(low, suit_power(ctx))
      end)

    100 - lowest
  end

  test "each Neutralize raises the next one's Suit Power cost by 5", ctx do
    assert spent(ctx, 1) == 15
    eventually(fn -> stacks(ctx) == 1 end, 2_000, "no cost debuff after the first Neutralize")
    assert spent(ctx, 2) == 20
    eventually(fn -> stacks(ctx) == 2 end, 2_000, "the second Neutralize added no stack")
  end
end
