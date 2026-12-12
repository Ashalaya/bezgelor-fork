defmodule BezgelorWorld.Spell.EsperAmpProcsTest do
  @moduledoc """
  Three Esper AMPs whose proc triggers the server did not fire.

    * B-I-N-G-O (41579, report 593), text 364171: "Landing a critical hit with a Builder has a
      chance to generate 1 Psi Point." Trigger 49, group 235 (the builders).
    * Quick Response (61006, report 590), text 530840: "Landing a Critical Hit with a Finisher
      grants a chance to reduce your cooldowns." Trigger 49, group 252 (the damage finishers).
    * Follow Through (56992, report 179), text 531416: "Landing an Assault Finisher grants an
      Empower." Trigger 27, group 608 (the assault finishers).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @bingo 41_579
  @bingo_point 32_822
  @quick_response 61_006
  @quick_response_cooldowns 61_007
  @follow_through 56_992
  @follow_through_empower 56_994
  @telekinetic_strike 32_893
  @mind_burst 32_809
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

  # Every hit a critical one, as far as the crit chance cap allows.
  defp always_crit(ctx) do
    {world_id, instance} = ctx.zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[ctx.player].properties, &Map.put(&1, 34, 1.0e9))
    end)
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
      Instance.change_vital(
        ctx.zone,
        ctx.player,
        @psi_points,
        if(spell4 == @mind_burst, do: 5, else: -5)
      )

      cast(ctx.zone, ctx.player, {:spell4, spell4}, ctx.mob, n)
      Process.sleep(2_200)
      wanted in starts()
    end)
  end

  test "B-I-N-G-O: a Builder's critical hit gives a Psi Point more", ctx do
    take_amp(ctx, @bingo)
    always_crit(ctx)
    assert casts?(ctx, @telekinetic_strike, @bingo_point, 6)
  end

  test "Quick Response: a Finisher's critical hit casts its cooldown reduction", ctx do
    take_amp(ctx, @quick_response)
    always_crit(ctx)
    assert casts?(ctx, @mind_burst, @quick_response_cooldowns, 6)
  end

  test "Quick Response: a Builder's critical hit does not", ctx do
    take_amp(ctx, @quick_response)
    always_crit(ctx)
    refute casts?(ctx, @telekinetic_strike, @quick_response_cooldowns, 3)
  end

  test "Follow Through: an Assault Finisher's hit grants the Empower", ctx do
    take_amp(ctx, @follow_through)
    assert casts?(ctx, @mind_burst, @follow_through_empower, 2)
  end

  test "Follow Through: a Builder's hit does not", ctx do
    take_amp(ctx, @follow_through)
    refute casts?(ctx, @telekinetic_strike, @follow_through_empower, 2)
  end

  # The Power! (57005, report 582) is on the critical-hit trigger the server already fires.
  test "The Power!: a critical hit grants the Empower", ctx do
    take_amp(ctx, 57_005)
    always_crit(ctx)
    assert casts?(ctx, @telekinetic_strike, 57_006, 6)
  end

  # True Sight (57786, report 583), text 533085: "While at or above 3 Psi Points gain an
  # Empower." Trigger 95 (the client's "OnResource1Gain test" row names it), condition 23651.
  test "True Sight: a Psi Point gained at three or more grants the Empower", ctx do
    take_amp(ctx, 57_786)
    Instance.change_vital(ctx.zone, ctx.player, @psi_points, 2)
    cast(ctx.zone, ctx.player, {:spell4, @telekinetic_strike}, ctx.mob, 1)
    Process.sleep(2_200)
    assert 57_787 in starts()
  end

  test "True Sight: below three Psi Points there is none", ctx do
    take_amp(ctx, 57_786)
    cast(ctx.zone, ctx.player, {:spell4, @telekinetic_strike}, ctx.mob, 1)
    Process.sleep(2_200)
    refute 57_787 in starts()
  end

  test "the switch: esper_amp_procs off fires none of them", ctx do
    Application.put_env(:bezgelor_world, :esper_amp_procs, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :esper_amp_procs) end)
    take_amp(ctx, @follow_through)
    refute casts?(ctx, @mind_burst, @follow_through_empower, 2)
  end
end
