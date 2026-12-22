defmodule BezgelorWorld.Combat.StealthDamageBreakTest do
  @moduledoc """
  GitHub #2911 (F48): damage takes a Stalker out of Stealth, unless the stealth row says it does not.

  Client data. "Stealth - Stalker - On" 38784 has two Stealth rows (effect type 83) that differ in
  dataBits02 and in their caster prerequisite: 83834 (0) without the Assassin AMP's spell 59389
  (prerequisite 16152), 95774 (1) with it (16153). Assassin (AMP 855, text 570537): "After ...s,
  taking damage will no longer break you out of Stealth"; its first 3 s are the proc 178239, which
  casts "Cancel Stealth for Assassin" 72838 on damage. Tactical Retreat's own stealth 38913 (row
  95779, dataBits02 1): "Prevents damage taken from breaking Stealth for ...s".
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @innate 46_073
  @stealth_on 38_784
  @assassin 59_389
  @assassin_window 178_239
  @tactical_retreat_stealth 38_913
  # A creature's ordinary attack.
  @source %{spell4_id: 3_941, root_spell4_id: 0}

  setup do
    packet_log(false)
    {zone, world} = start_zone()

    stalker =
      enter_player(zone, 10,
        class: 5,
        level: 15,
        position: @pos,
        health: 1_000_000,
        report: false
      )

    # It never swings by itself: each test lands its own hits.
    creature = spawn_creature(world, ahead(@pos, 0.0, 5.0), health: 100_000, level: 15)

    :ok =
      Instance.update_creature(zone, creature, fn c ->
        c |> Map.put(:script_flags, %{passive: true}) |> Map.put(:auto_attack, false)
      end)

    {:ok, zone: zone, stalker: stalker, creature: creature}
  end

  describe "without the Assassin AMP" do
    test "damage breaks Stealth inside the AMP's 3 s window", ctx do
      stealth(ctx, @innate)
      hit(ctx, 100)
      refute stealthed?(ctx), "a hit right after stealthing left the Stalker stealthed"
    end

    test "damage breaks Stealth after the AMP's 3 s window too", ctx do
      stealth(ctx, @innate)
      Process.sleep(3_300)
      assert stealthed?(ctx)
      hit(ctx, 100)
      refute stealthed?(ctx), "a hit 3.3 s after stealthing left the Stalker stealthed"
      # The whole buff goes, as a cancelled one does.
      refute aura?(ctx, &(&1.spell4_id == @stealth_on))
    end

    test "a hit that takes no health does not break Stealth", ctx do
      stealth(ctx, @innate)
      hit(ctx, 0)
      Process.sleep(300)
      assert stealthed?(ctx)
    end

    test "damage dealt to another player does not break Stealth", ctx do
      other =
        enter_player(ctx.zone, 11,
          class: 1,
          level: 15,
          position: @pos,
          health: 1_000_000,
          report: false
        )

      stealth(ctx, @innate)
      hit(%{ctx | stalker: other}, 100)
      Process.sleep(300)
      assert stealthed?(ctx)
    end

    # Our choice (docs/design/designed-values.md, "Stealth"): only a unit's hit counts.
    test "a fall that costs health does not break Stealth", ctx do
      stealth(ctx, @innate)
      before = player(ctx.zone, ctx.stalker).health
      Instance.fall_landed(ctx.zone, ctx.stalker, 39.0)
      assert player(ctx.zone, ctx.stalker).health < before
      assert stealthed?(ctx)
    end

    test "damage does not break Tactical Retreat's own stealth", ctx do
      stealth(ctx, @tactical_retreat_stealth)
      hit(ctx, 100)
      assert stealthed?(ctx), "a hit broke the stealth that prevents it"
    end
  end

  describe "with the Assassin AMP" do
    setup ctx do
      :sys.replace_state(via(ctx.zone), fn state ->
        put_in(state.player_info[ctx.stalker].spells[:amps], [@assassin])
      end)

      :ok
    end

    test "damage breaks Stealth inside its 3 s window", ctx do
      stealth(ctx, @innate)
      assert aura?(ctx, &(&1.effect_id == @assassin_window))
      hit(ctx, 100)
      eventually(fn -> not stealthed?(ctx) end, 2_000, "the AMP's window did not cancel Stealth")
    end

    test "damage does not break Stealth after its 3 s window", ctx do
      stealth(ctx, @innate)

      eventually(
        fn -> not aura?(ctx, &(&1.effect_id == @assassin_window)) end,
        5_000,
        "the AMP's window never ended"
      )

      hit(ctx, 100)
      Process.sleep(300)
      assert stealthed?(ctx), "a hit after the window broke Stealth in spite of the AMP"
    end
  end

  defp stealth(ctx, spell4_id) do
    cast(ctx.zone, ctx.stalker, {:spell4, spell4_id})
    eventually(fn -> stealthed?(ctx) end, 5_000, "#{spell4_id} never stealthed the Stalker")
  end

  # The creature's settled hit, through the zone's own dispatch: health, procs and auras.
  defp hit(%{zone: zone, stalker: victim, creature: creature}, amount) do
    before = player(zone, victim).health

    :sys.replace_state(via(zone), fn state ->
      {:noreply, state} =
        Instance.handle_info(
          {:creature_spell_impact, creature, victim, [{:damage, victim, amount, @source}], nil},
          state
        )

      state
    end)

    assert player(zone, victim).health == before - amount
  end

  defp stealthed?(ctx), do: PlayerAuras.stealthed?(info(ctx))

  defp aura?(ctx, match?),
    do: ctx |> info() |> Map.get(:auras, %{}) |> Map.values() |> Enum.any?(match?)

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.stalker]

  defp via({world, instance}), do: Instance.via_tuple(world, instance)
end
