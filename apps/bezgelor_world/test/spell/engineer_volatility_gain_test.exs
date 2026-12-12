defmodule BezgelorWorld.Spell.EngineerVolatilityGainTest do
  @moduledoc """
  Ricochet and Bio Shell build the Volatility their tooltips promise (reports 1076, 1854,
  1855).

  Client data: Ricochet's tooltip (text 361760) generates `$(eff=72569.data02rawint)`
  Volatility, an effect of "[Hidden] Engineer - Add 20 Volatility" (Spell4 35741); Bio Shell's
  (text 360858) `$(eff=73590.data02rawint)`, of "Add 30 Volatility" (Spell4 35967). Both give
  Resource1 only in combat (prerequisite 903). No row of either ability casts its spell, as
  with Pulse Blast's (`Spell.DesignedLinks`).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.{DesignedLinks, Vital}

  @pos {1000.0, 10.0, 1000.0}
  @ricochet 41_429
  @bio_shell 41_341
  @volatility 6

  setup do
    {zone, world_id} = start_zone()
    player = enter_player(zone, 1, position: @pos, health: 100_000, class: 2, level: 20)
    mob = spawn_creature(world_id, ahead(@pos, 0.0, 8.0), health: 100_000, level: 20)
    {:ok, zone: zone, player: player, mob: mob}
  end

  defp volatility(ctx) do
    info = zone_state(ctx.zone).player_info[ctx.player]
    Vital.value(%{class: 2, vitals: info.vitals, properties: info.properties}, @volatility)
  end

  # Cast, wait for the hit, then a moment for anything that follows it.
  defp built(ctx, spell4) do
    before = volatility(ctx)
    cast(ctx.zone, ctx.player, {:spell4, spell4}, ctx.mob, 1)
    eventually(fn -> creature(ctx.zone, ctx.mob).entity.health < 100_000 end, 8_000, "no hit")
    Process.sleep(500)
    volatility(ctx) - before
  end

  test "Ricochet builds 20, from the first shot", ctx do
    assert built(ctx, @ricochet) == 20
  end

  test "Bio Shell builds 30, from the first shell", ctx do
    assert built(ctx, @bio_shell) == 30
  end

  test "the switch leaves the two abilities as their rows have them", _ctx do
    Application.put_env(:bezgelor_world, :engineer_volatility_links, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :engineer_volatility_links) end)

    assert DesignedLinks.on_finish(%{id: @ricochet, base_spell_id: 25_626}) == []
    assert DesignedLinks.on_finish(%{id: @bio_shell, base_spell_id: 25_538}) == []
  end
end
