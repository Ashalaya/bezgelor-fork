defmodule BezgelorWorld.Spell.ChillSnareTest do
  @moduledoc """
  Spellslinger Chill (43609) hits the foes in its line (Spell4AoeTargetConstraints 407: 5) and
  its Proxy row (dataBits04 1) casts its snare (43612: CCState 21 for 4.5 s, stack group 851) once
  at every foe it hit (designed-values.md: a Proxy row's dataBits04 of 1 is one cast per unit).
  ServerSpellGo is how the client learns of a debuff (`Spell.AuraPackets`): a foe it hit shows
  no "Chill" of its own beside the snare (reports #1784: one creature showed two).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity, Telegraph}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Unit, Vital}

  @chill 43_609
  @chill_snare 43_612

  @pos {100.0, 0.0, 100.0}
  @exile 167
  @hostile 166

  defp spellslinger do
    class = 7

    vitals =
      for v <- [15, 18], {:ok, c} <- [Vital.canonical(v, class)], into: %{}, do: {c, 1_000.0}

    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: @exile,
      level: 21,
      health: 1_000,
      max_health: 1_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 21),
      alive?: true,
      class: class,
      vitals: vitals,
      abilities: [],
      action_set: [],
      auras: [],
      aura_casters: []
    }
  end

  defp creature(guid, position) do
    Unit.from_creature(%{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: 70_967,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        level: 21,
        health: 100_000,
        max_health: 100_000
      },
      spawn_def: %{faction1: @hostile, faction2: @hostile, entity_type: 0},
      ai: AI.new(position)
    })
  end

  # `distance` m straight ahead of the caster.
  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2, distance)

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        lo, hi when hi <= 103 -> div(lo + hi, 2)
        _lo, hi -> hi
      end
    }
  end

  # Cast `spell4_id` at `target` and run every execution and proxied cast it schedules: all the actions.
  defp cast_all(spell4_id, caster, units, target) do
    request = %{spell4_id: spell4_id, client_cast_id: 7, target_id: target}
    {state, actions} = Caster.cast(Caster.new(), request, caster, 1_000)
    follow(state, actions, caster, world([caster | units]), 1_000, 10)
  end

  defp follow(_state, actions, _caster, _world, _now, 0), do: actions

  defp follow(state, actions, caster, world, now, n) do
    {state, more} =
      Enum.reduce(actions, {state, []}, fn
        {:schedule, ms, id}, {state, acc} ->
          {state, out} = Caster.execute(state, id, caster, now + ms, world)
          {state, acc ++ out}

        {:delayed_cast, _ms, request}, {state, acc} ->
          {state, out} = Caster.cast(state, request, caster, now)
          {state, acc ++ out}

        _, acc ->
          acc
      end)

    if more == [], do: actions, else: actions ++ follow(state, more, caster, world, now, n - 1)
  end

  defp snares(actions, snare),
    do: for({:apply_aura, guid, %{spell4_id: ^snare}} <- actions, do: guid)

  # ServerSpellGo: the cast id and, per target, the unit and its entries `{spell4_effect_id,
  # time_remaining}` (TimeRemaining read unsigned, so -1 is 0xFFFFFFFF).
  defp go(data) do
    r = PacketReader.new(data)
    {cast_id, r} = bits(r, 32)
    {_ignore_cooldown, r} = bits(r, 1)
    {_destination, r} = bits(r, 96)
    {count, r} = bits(r, 8)

    {targets, _r} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {unit, r} = bits(r, 32)
        {_ndx_flags_count_result, r} = bits(r, 8 + 8 + 16 + 4)
        {entries, r} = bits(r, 8)

        {entries, r} =
          Enum.map_reduce(List.duplicate(nil, entries), r, fn _, r ->
            {effect_id, r} = bits(r, 19)
            {_unique_and_delay, r} = bits(r, 64)
            {remaining, r} = bits(r, 32)
            {info_type, r} = bits(r, 2)
            # Info type 1 carries a SpellEffectResult (7 uint32, 1 + 4 + 3 bits, a count byte).
            {_, r} = if info_type == 1, do: bits(r, 7 * 32 + 16), else: bits(r, 1)
            {{effect_id, remaining}, r}
          end)

        {{unit, entries}, r}
      end)

    {cast_id, targets}
  end

  defp bits(r, n) do
    {:ok, v, r} = PacketReader.read_bits(r, n)
    {v, r}
  end

  defp gos(actions), do: for({:to_all, :server_spell_go, data} <- actions, do: go(data))

  # Chill's own hit row and its snare's CCStateSet row (Spell4Effects).
  @chill_hit 100_005
  @snare_cc 100_011
  @until_removed 0xFFFF_FFFF

  test "Chill's hit leaves no lasting debuff on the foes it hits; its snare lasts 4.5 s" do
    me = spellslinger()

    foes =
      for {d, n} <- Enum.with_index([6.0, 10.0, 14.0], 1), do: creature(0x4000_0010 + n, ahead(d))

    [primary | _] = foes

    actions = cast_all(@chill, me, foes, primary.guid)
    snared = snares(actions, @chill_snare)
    foe_guids = Enum.map(foes, & &1.guid)

    entries =
      for {_cast, targets} <- gos(actions),
          {unit, entries} <- targets,
          entry <- entries,
          do: {unit, entry}

    # Every foe in the line is hit once. The hit is instant: a TimeRemaining of -1 would make the
    # client keep a "Chill" debuff on each of them until removed, which nothing ever removes, and
    # the snared foe would show a second "Chill" beside its snare (reports #1784).
    hits = for {unit, {@chill_hit, remaining}} <- entries, do: {unit, remaining}
    assert Enum.sort(Enum.map(hits, &elem(&1, 0))) == Enum.sort(foe_guids)

    assert Enum.all?(hits, fn {_unit, remaining} -> remaining != @until_removed end),
           inspect(hits)

    # Every foe it hits is snared, once each (the three foes of the line, not one of them).
    assert Enum.sort(snared) == Enum.sort(foe_guids)

    # The snare is the one timed debuff, 4.5 s, on each of those foes.
    assert Enum.sort(for({unit, {@snare_cc, remaining}} <- entries, do: {unit, remaining})) ==
             Enum.sort(for(guid <- foe_guids, do: {guid, 4_500}))
  end
end
