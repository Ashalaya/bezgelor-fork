defmodule BezgelorWorld.Spell.IllusionaryBladesTest do
  @moduledoc """
  The Esper's Illusion stacks add damage to Psychic Frenzy and Blade Dance (report 550).

  Client data: Illusionary Blades (43568) gives a stack of Illusion (83072) and puts the Proc
  83071 on the caster (effect 218841: trigger 13, casting the damage 83069 at the unit hit,
  for the spells of group 670: Psychic Frenzy and Blade Dance's hit). The tooltip (text
  406167): "Illusion: Deal additional magic damage with each hit of Psychic Frenzy or Blade
  Dance." The server fired no proc of trigger 13, so the extra damage never came.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @illusionary_blades 43_568
  @psychic_frenzy 36_009
  @blade_dance 32_999
  @illusion 83_072
  @extra_damage 83_069
  @psi_points 6

  setup do
    {zone, world_id} = start_zone()
    test = self()
    conn = spawn_link(fn -> forward(test) end)

    player =
      enter_player(zone, 1,
        position: @pos,
        health: 100_000,
        class: 3,
        level: 20,
        connection: conn
      )

    mob = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 100_000, level: 20)
    {:ok, zone: zone, player: player, mob: mob}
  end

  defp forward(test) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
      _ -> :ok
    end

    forward(test)
  end

  # The Spell4 of every ServerSpellStart that arrives within `ms`.
  defp starts(ms), do: starts(System.monotonic_time(:millisecond) + ms, [])

  defp starts(deadline, acc) do
    receive do
      {:sent, :server_spell_start, data} ->
        {:ok, _cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell4, _} = PacketReader.read_bits(reader, 18)
        starts(deadline, [spell4 | acc])

      {:sent, _, _} ->
        starts(deadline, acc)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> Enum.reverse(acc)
    end
  end

  defp press(ctx, spell4, n) do
    Instance.change_vital(ctx.zone, ctx.player, @psi_points, 5)
    cast(ctx.zone, ctx.player, {:spell4, spell4}, ctx.mob, n)
  end

  defp illusion?(ctx) do
    auras = zone_state(ctx.zone).player_info[ctx.player] |> Map.get(:auras, %{}) |> Map.values()
    Enum.any?(auras, &(&1.spell4_id == @illusion))
  end

  defp with_illusion(ctx) do
    press(ctx, @illusionary_blades, 1)
    eventually(fn -> illusion?(ctx) end)
    starts(1_500)
  end

  defp stacks(ctx) do
    auras = zone_state(ctx.zone).player_info[ctx.player] |> Map.get(:auras, %{}) |> Map.values()

    auras
    |> Enum.filter(&(&1.spell4_id == @illusion))
    |> Enum.map(& &1.stacks)
    |> Enum.max(fn -> 0 end)
  end

  defp gain(ctx, n) do
    press(ctx, @illusionary_blades, n)
    eventually(fn -> stacks(ctx) == n end, 5_000, "no stack #{n}")
    System.monotonic_time(:millisecond)
  end

  defp wait_until_ms(at), do: Process.sleep(max(at - System.monotonic_time(:millisecond), 0))

  # Tooltip text 735664: "If Illusionary Blades is not cast for 8 s, remove 1 Illusion every 1 s."
  @tag timeout: 60_000
  test "a new cast starts the 8 s again, then the stacks leave one at a time", ctx do
    first = gain(ctx, 1)
    wait_until_ms(first + 5_000)
    second = gain(ctx, 2)

    # 10 s after the first cast, 5 s after the second: both stacks stand.
    wait_until_ms(first + 10_000)
    assert stacks(ctx) == 2

    # 8 s after the last cast one leaves; the other a second later.
    eventually(fn -> stacks(ctx) < 2 end, 6_000, "no stack left after 8 s without a cast")
    assert stacks(ctx) == 1
    assert System.monotonic_time(:millisecond) - second >= 7_500
    eventually(fn -> stacks(ctx) == 0 end, 4_000, "the last stack stayed")
  end

  # {Illusionary Blades, its stack aura, the extra damage it casts}: tiers 5 (tier 4 in game)
  # and 9 (tier 8 in game).
  for {blades, stack, extra} <- [{51_910, 83_072, 83_118}, {54_814, 83_137, 83_122}] do
    @tag timeout: 60_000
    test "tier row #{blades}: three casts give three stacks, and Frenzy's hit carries the extra damage",
         ctx do
      count = fn ->
        zone_state(ctx.zone).player_info[ctx.player]
        |> Map.get(:auras, %{})
        |> Map.values()
        |> Enum.filter(&(&1.spell4_id == unquote(stack)))
        |> Enum.map(& &1.stacks)
        |> Enum.max(fn -> 0 end)
      end

      for n <- 1..3 do
        press(ctx, unquote(blades), n)
        eventually(fn -> count.() == n end, 5_000, "no stack #{n}")
        Process.sleep(1_000)
      end

      starts(500)
      press(ctx, @psychic_frenzy, 4)
      assert unquote(extra) in starts(2_500)
    end
  end

  test "Psychic Frenzy's hit carries the Illusion's extra damage", ctx do
    with_illusion(ctx)
    press(ctx, @psychic_frenzy, 2)
    assert @extra_damage in starts(2_500)
  end

  test "Blade Dance's hits carry the Illusion's extra damage", ctx do
    with_illusion(ctx)
    press(ctx, @blade_dance, 2)
    assert @extra_damage in starts(2_500)
  end

  test "without an Illusion Psychic Frenzy has no extra damage", ctx do
    press(ctx, @psychic_frenzy, 2)
    refute @extra_damage in starts(2_500)
  end
end
