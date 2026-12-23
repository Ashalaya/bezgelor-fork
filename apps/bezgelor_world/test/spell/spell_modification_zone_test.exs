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

defmodule BezgelorWorld.Spell.TierBuffDrainZoneTest do
  @moduledoc """
  The Engineer's "Bio Shell is now instant" (69557), which the On Start passive (58450, row 174680, trigger 87)
  puts on between 30 and 70 Volatility with Bio Shell at tier 5 on the bar. Out of combat Volatility drains
  without a spell; the buff comes on when the drain brings it into the range, as the Volatility AMPs' buffs do.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorDb.ActionSets
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Zone.Instance

  @engineer 2
  @bio_shell 25_538
  @on_start 58_450
  @instant 69_557
  @volatility 6

  setup do
    # The class passives are off in the tests' config; this one is about the Engineer's.
    before = Application.get_env(:bezgelor_world, :innate_passives)
    Application.put_env(:bezgelor_world, :innate_passives, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :innate_passives, before) end)

    {zone, _world_id} = start_zone()
    {:ok, zone: zone}
  end

  defp info(zone, guid), do: zone_state(zone).player_info[guid]

  defp has?(zone, guid, spell4_id),
    do: Enum.any?(Map.values(Map.get(info(zone, guid), :auras) || %{}), &(&1.spell4_id == spell4_id))

  # An Engineer out of combat with Bio Shell at `tier`, at 80 Volatility that no spell gave.
  defp draining(zone, id, tier) do
    set = %{ActionSets.empty_set() | slots: %{0 => @bio_shell}, tiers: %{@bio_shell => tier}}
    :ok = Persistence.save(id, %{ActionSets.new_state() | sets: %{0 => set, 1 => set}})
    on_exit(fn -> Persistence.reset(id) end)
    guid = enter_player(zone, id, class: @engineer, level: 50)
    eventually(fn -> has?(zone, guid, @on_start) end, 5_000, "the On Start passive never came on")

    {world_id, instance} = zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      put_in(state, [:player_info, guid, :vitals, @volatility], 80.0)
    end)

    refute has?(zone, guid, @instant)
    guid
  end

  test "Volatility draining to 70 puts the buff on at tier 5", %{zone: zone} do
    guid = draining(zone, 88_101, 5)

    eventually(
      fn -> has?(zone, guid, @instant) end,
      8_000,
      "no buff #{@instant} while the Volatility drained from 80"
    )

    assert info(zone, guid).vitals[@volatility] < 71
  end

  test "not at tier 4", %{zone: zone} do
    guid = draining(zone, 88_102, 4)

    eventually(
      fn ->
        refute has?(zone, guid, @instant)
        info(zone, guid).vitals[@volatility] < 30
      end,
      12_000,
      "the Volatility did not drain below 30"
    )
  end
end
