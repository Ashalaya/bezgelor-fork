defmodule BezgelorWorld.Combat.TelegraphRowsTest do
  @moduledoc """
  Which Spell4Telegraph rows of a cast hit (`BezgelorWorld.Spell.TelegraphRows`): when an execution
  has rows with TelegraphDamageFlags 0x40 (rows the client never draws) those are its hit areas and
  the rest are decals; otherwise every row hits, rows of identical geometry as one target.

  The day-one levelling runs (docs/research/2026-10-12-day-one.md) found the Esper killing 2.7 times
  faster than the Warrior and Spellslinger: Telekinetic Strike (three rows of one shape) hit a lone
  creature three times per cast. docs/research/2026-10-13-telegraph-rows.md has the client evidence
  for the flag rule.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{Caster, CastMethod, TelegraphRows, Unit}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 60_000

  @pos {1000.0, 10.0, 1000.0}
  @telekinetic_strike 19102
  @relentless_strikes 18309
  @tremor 36227
  @resources [{6, 1_000}, {8, 100}, {9, 100}, {15, 1_000}]

  setup do
    packet_log(false)
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  # {caster, target, spell4, damage} of the hits in `packets`: the ServerSpellGo results (a direct hit)
  # and the CombatLogDamage entries (a tick).
  defp damage_entries(packets) do
    SpellPacketDecode.go_hits(packets) ++
      for {:server_combat_log, data} <- packets, entry = damage_entry(data), entry != nil, do: entry
  end

  defp damage_entry(data) do
    r = PacketReader.new(data)

    with {:ok, 3, r} <- PacketReader.read_bits(r, 6),
         {:ok, mitigated, r} <- PacketReader.read_uint32(r),
         {:ok, _raw, r} <- PacketReader.read_uint32(r),
         {:ok, shield, r} <- PacketReader.read_uint32(r),
         {:ok, absorbed, r} <- PacketReader.read_uint32(r),
         {:ok, _overkill, r} <- PacketReader.read_uint32(r),
         {:ok, _glance, r} <- PacketReader.read_uint32(r),
         {:ok, _, r} <- PacketReader.read_bits(r, 3),
         {:ok, _, r} <- PacketReader.read_bits(r, 3),
         {:ok, _, r} <- PacketReader.read_bits(r, 8),
         {:ok, caster, r} <- PacketReader.read_uint32(r),
         {:ok, target, r} <- PacketReader.read_uint32(r),
         {:ok, spell4, _} <- PacketReader.read_bits(r, 18) do
      {caster, target, spell4, mitigated + shield + absorbed}
    else
      _ -> nil
    end
  end

  defp spell4!(id) do
    {:ok, spell4} = Store.get(:spells, id)
    spell4
  end

  defp connection_of(zone, guid), do: zone_state(zone).player_info[guid].connection

  # The damage entries one cast of `spell` (a Spell4Base id or `{:spell4, id}`) by a level 7
  # character of `class` puts on a lone creature 3 units ahead.
  defp hits_of_one_cast(ctx, id, class, spell) do
    {player, creature} = place(ctx, id, class)
    hits(ctx, id, player, creature, spell)
  end

  defp place(ctx, id, class) do
    player =
      enter_player(ctx.zone, id, class: class, level: 7, position: @pos, yaw: 0.0, health: 2_000)

    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), health: 1_000_000, level: 7)
    view(creature, connection_of(ctx.zone, player))

    # Full class resources (Volatility, Actuators, Suit Power, Spell Power, Focus): as class_kits_test.
    for {vital, amount} <- @resources, do: Instance.change_vital(ctx.zone, player, vital, amount)
    {player, creature}
  end

  defp hits(ctx, id, player, creature, spell) do
    flush_sent()
    cast(ctx.zone, player, spell, creature, 1)

    id
    |> then(&collect(3_000, &1))
    |> damage_entries()
    |> Enum.filter(fn {caster, target, _, _} -> caster == player and target == creature end)
  end

  # Per execution of `spell4_id` cast from @pos facing yaw 0: the rows (placed as the caster
  # places them) that contain the creature, all rows and the hit areas.
  defp rows_containing(ctx, spell4_id, creature) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    target = Unit.from_creature(creature(ctx.zone, creature))
    placed = Caster.telegraphs(spell4, %{position: @pos, rotation: {0.0, 0.0, 0.0}})

    for step <- spell4 |> CastMethod.schedule(0) |> Map.fetch!(:steps) do
      active = Enum.filter(placed, &CastMethod.in_phase?(&1.telegraph_damage, step.phase))

      inside = fn rows ->
        Enum.filter(rows, &Telegraph.inside?(&1, target.position, target.hit_radius))
      end

      %{all: inside.(active), hit_areas: inside.(TelegraphRows.hit_areas(active, step.phase))}
    end
  end

  test "Telekinetic Strike (three telegraph rows of one shape) hits a lone creature once", ctx do
    assert [{_, _, 32893, damage}] = hits_of_one_cast(ctx, 3, 3, @telekinetic_strike)
    assert damage > 0
  end

  test "Relentless Strikes (one telegraph row) hits a lone creature once", ctx do
    assert [{_, _, _spell4, _damage}] = hits_of_one_cast(ctx, 1, 1, @relentless_strikes)
  end

  test "a cast does the effect's damage, not the effect's damage once per decal row", ctx do
    [{_, _, _, damage}] = hits_of_one_cast(ctx, 3, 3, @telekinetic_strike)
    # Telekinetic Strike at level 7: a base value of 137 (the client's formula, DamageCalculator),
    # 95-103% variance, a level 7 creature's armor, a crit up to 1.5x: well under twice that.
    assert damage < 137 * 2
  end

  test "Hyper Wave (a hidden row and two preview decals, displayFlags 1 and 2) hits once", ctx do
    assert [{_, _, 41275, _}] = hits_of_one_cast(ctx, 2, 2, 25472)
  end

  test "Zap (a hidden row and a decal drawn 1 unit ahead of it) hits once", ctx do
    # The geometry stop-gap counted the decal as a second area: two hits.
    assert [{_, _, 41438, _}] = hits_of_one_cast(ctx, 2, 2, 25635)
  end

  test "Precision Strike (two identical rows, no hidden row: the stop-gap) hits once", ctx do
    assert [{_, _, 38989, _}] = hits_of_one_cast(ctx, 5, 5, {:spell4, 38989})
  end

  # Gamma Rays (Spell4 29874) draws three lanes and does its own damage in the centre one; the side
  # lanes belong to Left Line (34775) and Right Line (35886), Proxy spells with a hidden hit row each.
  @gamma_rays 29874
  @gamma_lines [34775, 35886]

  test "Gamma Rays hits once per beam: the centre lane itself, each side lane by its Line spell (bez-4bpk)",
       ctx do
    # Production report 14: 5 hits with all three beams on the creature, 2 with only a side beam.
    {player, creature} = place(ctx, 4, 4)
    [%{all: lanes}] = rows_containing(ctx, @gamma_rays, creature)
    assert length(lanes) >= 2

    hits = hits(ctx, 4, player, creature, {:spell4, @gamma_rays})
    base = Enum.filter(hits, &(elem(&1, 2) == @gamma_rays))
    lines = Enum.filter(hits, &(elem(&1, 2) in @gamma_lines))

    assert length(base) == 1
    assert length(lines) == length(lanes) - 1
    assert length(hits) == length(lanes)
  end

  test "Gamma Rays' own hit area is its centre lane; a spell whose Proxy repeats its one area keeps it" do
    placed = Caster.telegraphs(spell4!(@gamma_rays), %{position: @pos, rotation: {0.0, 0.0, 0.0}})
    assert length(placed) == 3

    assert [%{telegraph_damage: %{id: 310}}] =
             TelegraphRows.without_proxy_lanes(placed, @gamma_rays, -1)

    # Relentless Strikes (32078): its one row is also its Proxy's lane; it keeps it.
    relentless = Caster.telegraphs(spell4!(32078), %{position: @pos, rotation: {0.0, 0.0, 0.0}})
    assert relentless != []
    assert TelegraphRows.without_proxy_lanes(relentless, 32078, -1) == relentless

    assert TelegraphRows.proxy_lanes?(@gamma_rays)
    refute TelegraphRows.proxy_lanes?(32078)
  end

  test "Tremor (its line is its Proxy's lane) hits a creature on the line only with the eruption",
       ctx do
    # Tremor (36227) only proxies: the line (36637, hidden row 1015) proxies the eruption (38998)
    # onto every unit it holds, and the eruption's two Damage rows (the client data has two) hit once
    # each. The line lane drops out of Tremor's own hit areas (bez-4bpk) without changing that.
    {player, creature} = place(ctx, 1, 1)
    hits = hits(ctx, 1, player, creature, {:spell4, @tremor})

    damage_rows =
      38_998 |> Store.get_spell4_effects() |> Enum.count(&(&1.effectType == 8))

    assert damage_rows == 2
    assert length(hits) == damage_rows
    assert Enum.all?(hits, &(elem(&1, 2) == 38_998))
  end

  test "Bolt Caster (three drawn lanes, one hidden lane per phase) hits once per phase whose hidden lane holds the creature",
       ctx do
    {player, creature} = place(ctx, 2, 2)
    phases = rows_containing(ctx, 34836, creature)
    expected = phases |> Enum.map(&length(&1.hit_areas)) |> Enum.sum()
    every_lane = phases |> Enum.map(&length(&1.all)) |> Enum.sum()
    # The drawn lanes would add hits: the rule matters here.
    assert expected >= 1 and expected < every_lane

    hits =
      ctx |> hits(2, player, creature, {:spell4, 34836}) |> Enum.filter(&(elem(&1, 2) == 34836))

    assert length(hits) == expected
  end
end
