defmodule BezgelorWorld.Spell.WhiplashTargetsTest do
  @moduledoc """
  Whiplash hits every foe in its area (issue 1234), with the client's tables.

  Whiplash (Spell4Base 23500, tier 1 Spell4 39157: "Deal ... physical damage twice to
  $(spell=39157.aoeTc) foes", constraints 694: 360 degrees, 5 targets, 0-6.5 m, Closest) draws a
  6.5 m cone of 90 degrees (TelegraphDamage 2071, shape 4) and has only Proxy rows: Slash 1 (39167)
  and Slash 2 (39169) at the telegraph targets (targetFlags 0x4), each a Damage row aimed at its
  primary target (0x2), and 39162, a VitalModifier on the caster (0x1). All three Proxy rows have
  `dataBits04` 1.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity, Telegraph}
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Unit, Vital}

  @whiplash 39_157
  @slash_1 39_167
  @slash_2 39_169
  @whiplash_resource 39_162

  @stalker 5
  @pos {100.0, 0.0, 100.0}
  @exile 167
  @hostile 166

  defp player(guid, class, position) do
    vitals =
      for v <- [15, 18], {:ok, c} <- [Vital.canonical(v, class)], into: %{}, do: {c, 1_000.0}

    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: @exile,
      level: 8,
      health: 1_000,
      max_health: 1_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 8) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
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
        level: 8,
        health: 1_000,
        max_health: 1_000
      },
      spawn_def: %{faction1: @hostile, faction2: @hostile, entity_type: 0},
      ai: AI.new(position)
    })
  end

  # `distance` m from the caster, `degrees` round from its facing.
  defp at(distance, degrees),
    do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2 + degrees * :math.pi() / 180, distance)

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

  # Cast `spell4_id` and run everything it leads to, as the zone does: its executions, the casts it
  # proxies (at once or delayed) and theirs. Every action, in order.
  defp cast_all(spell4_id, caster, units, target) do
    request = %{spell4_id: spell4_id, client_cast_id: 7, target_id: target}
    {state, actions} = Caster.cast(Caster.new(), request, caster, 1_000)
    drain(state, actions, caster, world([caster | units]), 1_000, 50)
  end

  defp drain(_state, actions, _caster, _world, _now, 0), do: actions

  defp drain(state, actions, caster, world, now, budget) do
    Enum.reduce(actions, {state, []}, fn
      {:schedule, ms, id} = action, {state, acc} ->
        {state, more} = Caster.execute(state, id, caster, now + ms, world)
        {state, acc ++ [action | drain(state, more, caster, world, now + ms, budget - 1)]}

      {:delayed_cast, ms, request} = action, {state, acc} ->
        {state, more} = Caster.cast(state, request, caster, now + ms)
        {state, acc ++ [action | drain(state, more, caster, world, now + ms, budget - 1)]}

      action, {state, acc} ->
        {state, acc ++ [action]}
    end)
    |> elem(1)
  end

  test "the data: a 5-foe cone whose damage is in two proxied slashes, each Proxy row dataBits04 1" do
    assert %{targetCount: 5, angle: angle, maxRange: 6.5} =
             Store.spell4_aoe_target_constraints(@whiplash)

    assert angle == 360

    proxies = for %{effectType: 0x1A} = e <- Store.get_spell4_effects(@whiplash), do: e

    assert Enum.sort(for e <- proxies, do: {e.dataBits00, e.targetFlags, e.dataBits04}) ==
             [{@whiplash_resource, 4, 1}, {@slash_1, 4, 1}, {@slash_2, 4, 1}]

    for slash <- [@slash_1, @slash_2] do
      assert [%{effectType: 0x08, targetFlags: 2} | _] = Store.get_spell4_effects(slash)
    end
  end

  test "Whiplash (39157) deals both slashes to each of three foes in its cone, and its caster row once" do
    stalker = player(0x2000_0001, @stalker, @pos)

    foes =
      for {d, deg, n} <- [{2.0, -20.0, 1}, {3.0, 0.0, 2}, {4.0, 20.0, 3}],
          do: creature(0x4000_0010 + n, at(d, deg))

    actions = cast_all(@whiplash, stalker, foes, stalker.guid)

    hits = for {:damage, guid, amount, _} <- actions, amount > 0, do: guid

    for foe <- foes do
      assert Enum.count(hits, &(&1 == foe.guid)) == 2,
             "foe #{foe.guid}: #{Enum.count(hits, &(&1 == foe.guid))} hits of 2 (#{inspect(hits)})"
    end

    # The row aimed at the caster through the telegraph targets (39162, a VitalModifier on the
    # caster) still goes off once per execution, not once per foe.
    assert length(for {:modify_vital, guid, _, _} <- actions, guid == stalker.guid, do: guid) == 1
  end
end
