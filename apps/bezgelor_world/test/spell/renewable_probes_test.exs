defmodule BezgelorWorld.Spell.RenewableProbesTest do
  @moduledoc """
  Renewable Probes (Medic AMP 646, Spell4 58910; GitHub #1788): "Renewable Probes does not reset the
  Devastator Probes cooldown". Its Proc row is trigger 27 on Spell4Base 25670, the Devastator Probes'
  detonation, and casts 41473: ModifySpellCooldown, Spell4Base 25666 (Devastator Probes), reset. The
  server fired trigger 27 only for two Esper AMPs.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @renewable_probes 58_910
  @reset_devastator 41_473
  # Medic - Devastator Probes - T. Detonate - Tier 1 (Spell4Base 25670), and another Medic spell.
  @detonate 52_331
  @discharge 38_201

  setup do
    {zone, world_id} = start_zone()
    test = self()
    conn = spawn_link(fn -> forward(test) end)

    player =
      enter_player(zone, 1,
        position: @pos,
        health: 100_000,
        class: 4,
        level: 50,
        connection: conn
      )

    mob = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 10_000_000, level: 50)
    {:ok, zone: zone, player: player, mob: mob}
  end

  defp forward(test) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, data}} -> send(test, {:start, data})
      _ -> :ok
    end

    forward(test)
  end

  defp starts(acc \\ []) do
    receive do
      {:start, data} ->
        {:ok, _cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell4, _} = PacketReader.read_bits(reader, 18)
        starts([spell4 | acc])
    after
      0 -> acc
    end
  end

  defp take_amp(ctx, amp) do
    cast(ctx.zone, ctx.player, {:spell4, amp}, ctx.player, 90)

    eventually(
      fn ->
        zone_state(ctx.zone).player_info[ctx.player]
        |> Map.get(:auras, %{})
        |> Map.values()
        |> Enum.any?(&(&1.spell4_id == amp))
      end,
      5_000,
      "no AMP aura"
    )

    starts()
  end

  # Press `spell4` up to `tries` times; true as soon as a cast of `wanted` is seen.
  defp casts?(ctx, spell4, wanted, tries) do
    Enum.any?(1..tries, fn n ->
      cast(ctx.zone, ctx.player, {:spell4, spell4}, ctx.mob, n)
      Process.sleep(2_200)
      wanted in starts()
    end)
  end

  test "a Devastator Probes detonation resets Devastator Probes", ctx do
    take_amp(ctx, @renewable_probes)
    assert casts?(ctx, @detonate, @reset_devastator, 3)
  end

  test "another Medic hit does not", ctx do
    take_amp(ctx, @renewable_probes)
    refute casts?(ctx, @discharge, @reset_devastator, 2)
  end
end
