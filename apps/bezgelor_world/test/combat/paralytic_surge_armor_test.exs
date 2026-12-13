defmodule BezgelorWorld.Combat.ParalyticSurgeArmorTest do
  @moduledoc """
  The Medic's Paralytic Surge (Spell4Base 26543) at a creature in front: one damage hit and one Stun
  per foe, and the interrupt armor its tooltip names.

  Its tiers have two telegraph rows, neither hidden (TelegraphDamage 2888, a square turned 45
  degrees 9.3 m ahead, and 2889, a long cone): together they draw one area. A creature a few metres
  ahead stands in both. Its Stun row (CCStateSet, Spell4Effects 96126 at tier 1, 122800 at tier 5)
  holds the armor it destroys in dataBits03: 1 up to tier 4, 2 from tier 5 (the tooltips print
  `$(eff=96126.data03rawInt)` and `$(eff=122800.data03rawInt)`; text 515570, the tier 5 note, says
  "Now destroys 2 Interrupt Armor").
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, TelegraphRows, Unit}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 60_000

  @pos {1000.0, 10.0, 1000.0}
  @tier1 42_352
  @tier5 51_982
  @armor 5
  @resources [{6, 1_000}, {8, 100}, {9, 100}, {15, 1_000}]

  setup do
    packet_log(false)
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp connection_of(zone, guid), do: zone_state(zone).player_info[guid].connection

  # A level 50 Medic facing a creature with @armor interrupt armor 4 m ahead.
  defp place(ctx, id) do
    player =
      enter_player(ctx.zone, id, class: 4, level: 50, position: @pos, yaw: 0.0, health: 100_000)

    creature =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0),
        health: 50_000_000,
        level: 50,
        interrupt_armor: @armor
      )

    view(creature, connection_of(ctx.zone, player))
    for {vital, amount} <- @resources, do: Instance.change_vital(ctx.zone, player, vital, amount)
    {player, creature}
  end

  # The creature's interrupt armor and the damage hits on it after one cast of `spell4_id`.
  defp cast_once(ctx, id, spell4_id) do
    {player, creature} = place(ctx, id)

    # The creature is inside both of the spell's rows: the case the issue is about.
    {:ok, spell4} = Store.get(:spells, spell4_id)
    target = Unit.from_creature(creature(ctx.zone, creature))
    placed = Caster.telegraphs(spell4, %{position: @pos, rotation: {0.0, 0.0, 0.0}})
    areas = TelegraphRows.hit_areas(placed)
    assert length(areas) == 2
    assert Enum.all?(areas, &Telegraph.inside?(&1, target.position, target.hit_radius))

    flush_sent()
    cast(ctx.zone, player, {:spell4, spell4_id}, creature, 1)

    hits =
      collect(2_000, id)
      |> SpellPacketDecode.go_hits({player, spell4_id})
      |> Enum.filter(fn {caster, unit, _, _} -> caster == player and unit == creature end)

    {Map.get(creature(ctx.zone, creature), :interrupt_armor), hits}
  end

  test "tier 1 hits a creature in both rows once and destroys 1 interrupt armor", ctx do
    {armor, hits} = cast_once(ctx, 1, @tier1)
    assert length(hits) == 1
    assert armor == @armor - 1
  end

  test "tier 5 hits a creature in both rows once and destroys 2 interrupt armor", ctx do
    {armor, hits} = cast_once(ctx, 2, @tier5)
    assert length(hits) == 1
    assert armor == @armor - 2
  end
end
