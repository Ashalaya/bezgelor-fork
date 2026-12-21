defmodule BezgelorWorld.Spell.GroundTelegraphPlacementTest do
  @moduledoc """
  Where a ground-targeted spell's telegraphs are placed (`Spell.Caster.telegraphs/3`). The client files a
  spell's TelegraphDamage rows by targetTypeFlags (0x1 the caster, 0x2 the target, 0x8 the field position)
  and places a row with no flag nowhere (WildStar64.exe 0x14056259e, 0x140541130).

    * Rocket Barrage (36177, "Storm the Gates" 4670, GitHub #1735): its one row (9327, a 5 m circle) has no
      flag, which the client draws nowhere; the server took it under the pilot, so the Murgh it was aimed
      at took nothing. A ground cast's row with no flag is now at the point too (designed).
    * Concussion Grenade (28562): its row has flag 0x8, so its circle is at the point, not under the thrower.

  The harness is `Spell.AoeTargetLimitTest`'s.

  An area spell takes at most its AoE target count (Spell4AoeTargetConstraints `targetCount`, the
  tooltips' `$(spell=N.aoeTc)`), the units it is for, by its `targetSelection`
  (`BezgelorWorld.Spell.AoeTargets`), with the client's tables: Mending Probes (41333: "yourself
  and 4 allies", Closest, preferred: no probes of this Medic yet), Atomic Surge (32351: 5 closest
  foes in a 12 m circle), Nullifier (70757: no constraints), and every level 1-15 class ability
  and creature spell that has a limit.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity, Telegraph}
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AoeTargets, Caster, PlayerProperties, Unit, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @pos {100.0, 0.0, 100.0}
  @exile 167
  # A Dominion creature: hostile to Exile players (167); 171 is friendly to them (M.A.C.).
  @hostile 166

  defp player(guid, class, position, attrs \\ %{}) do
    vitals =
      for v <- [15, 18], {:ok, c} <- [Vital.canonical(v, class)], into: %{}, do: {c, 1_000.0}

    Map.merge(
      %{
        guid: guid,
        type: :player,
        entity_type: 20,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: @exile,
        level: 15,
        health: 1_000,
        max_health: 1_000,
        shield: 0,
        max_shield: 0,
        properties: PlayerProperties.base(class, 15) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
        alive?: true,
        class: class,
        vitals: vitals,
        abilities: [],
        action_set: [],
        auras: [],
        aura_casters: []
      },
      attrs
    )
  end

  defp creature(guid, position, faction, cid \\ 70_967) do
    Unit.from_creature(%{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: cid,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        level: 15,
        health: 1_000,
        max_health: 1_000
      },
      spawn_def: %{faction1: faction, faction2: faction, entity_type: 0},
      ai: AI.new(position)
    })
  end

  # `distance` m from the caster, `degrees` round from its facing.
  defp at(distance, degrees \\ 0.0),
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

  # Cast and execute `spell4_id` from `caster` among `units`: the execution's actions.

  defp run(spell4_id, caster, units, point) do
    request = %{spell4_id: spell4_id, client_cast_id: 7, target_id: 0, ground_position: point}
    {state, actions} = Caster.cast(Caster.new(), request, caster, 1_000)

    case for({:schedule, _, id} <- actions, do: id) do
      [cast_id | _] -> Caster.execute(state, cast_id, caster, 1_000, world([caster | units]))
      [] -> {state, actions}
    end
  end

  # The units an aimed cast of `spell4_id` lands an effect on, its proxies' executions included.
  defp hit(spell4_id, caster, units, point) do
    {state, actions} = run(spell4_id, caster, units, point)

    later =
      for {:schedule, ms, id} <- actions,
          do: elem(Caster.execute(state, id, caster, 1_000 + ms, world([caster | units])), 1)

    (actions ++ List.flatten(later))
    |> Enum.flat_map(fn
      {:impact, _ms, guid, _effects, _} -> [guid]
      {:damage, guid, _, _} -> [guid]
      {:cc, guid, _} -> [guid]
      {:spell_success, _, guids} -> guids
      _ -> []
    end)
    |> Enum.uniq()
  end

  test "Rocket Barrage lands where it is aimed, 20 m off, on the Murgh and the hut script unit there" do
    pilot = player(0x2000_0001, 1, @pos)
    murgh = creature(0x4000_0011, at(20.5), @hostile, 22_373)
    hut = creature(0x4000_0012, at(19.0, 3.0), @hostile, 17_333)
    near_pilot = creature(0x4000_0013, at(2.0), @hostile, 22_374)

    targets = hit(36_177, pilot, [murgh, hut, near_pilot], at(20.0))
    assert murgh.guid in targets and hut.guid in targets
    refute near_pilot.guid in targets
  end

  test "placed at a point: flag 0x8 rows and rows with no flag at the point; elsewhere as before" do
    {:ok, grenade} = Store.get(:spells, 28_562)
    {:ok, barrage} = Store.get(:spells, 36_177)
    thrower = player(0x2000_0001, 1, @pos)
    point = at(15.0)

    # Concussion Grenade (28562): its row has flag 0x8.
    assert [%{position: ^point}] = Caster.telegraphs(grenade, thrower, point)
    # Without a point (a cast the server places itself) it stays on the caster.
    assert [%{position: @pos}] = Caster.telegraphs(grenade, thrower)
    # Rocket Barrage (36177): its one row has no flag.
    assert [%{position: ^point}] = Caster.telegraphs(barrage, thrower, point)
    assert [%{position: @pos}] = Caster.telegraphs(barrage, thrower)
  end

  # TelegraphDamage.telegraphDamageFlags 0x100: the ground reticle, drawn while the player aims. Its row
  # (11101) has targetTypeFlags 1 (the caster), so the shape was placed under the thrower, 15 m from where the
  # potion was thrown.
  @reticle 0x100

  defp rows(spell4_id), do: Store.get_spell4_telegraphs(spell4_id)

  defp flags(row), do: Map.get(row, :targetTypeFlags) || 0
  defp reticle?(row), do: Bitwise.band(Map.get(row, :telegraphDamageFlags) || 0, @reticle) != 0

  test "a thrown potion's ground reticle (flag 0x100 on a caster row) is at the point it was thrown to" do
    {:ok, potion} = Store.get(:spells, 35_169)
    thrower = player(0x2000_0001, 1, @pos)
    point = at(15.0)

    assert Enum.any?(rows(35_169), &(reticle?(&1) and Bitwise.band(flags(&1), 0xA) == 0))
    telegraphs = Caster.telegraphs(potion, thrower, point)
    assert Enum.all?(telegraphs, &(&1.position == point)), inspect(telegraphs)
    # Without a point it stays on the caster.
    assert Enum.all?(Caster.telegraphs(potion, thrower), &(&1.position == @pos))
  end

  test "Voidspring and Tether Mine's rows lie where they did: the target or field rows at the point, the rest as before" do
    thrower = player(0x2000_0001, 1, @pos)
    point = at(15.0)

    for id <- [39_134, 38_860, 35_169] do
      {:ok, spell} = Store.get(:spells, id)

      placed =
        Enum.zip(rows(id), Caster.telegraphs(spell, thrower, point))
        |> Enum.map(fn {row, t} -> {row, t.position} end)

      for {row, position} <- placed do
        at_point? = Bitwise.band(flags(row), 0xA) != 0 or flags(row) == 0 or reticle?(row)
        expected = if at_point?, do: point, else: @pos

        assert position == expected,
               "Spell4 #{id}, row #{Map.get(row, :id)}: #{inspect(position)}"
      end
    end
  end

  test "the Eldan Beacon's 40 m reticle circle, as wide as its 40 m range, stays at the caster" do
    thrower = player(0x2000_0001, 1, @pos)
    point = at(30.0)

    # 56441, 56456, 56457 and 56460 to 56465: one row (8322, a 40 m circle, 0x120, the caster's flag), range 40 m.
    for id <- [56_441, 56_456, 56_457] ++ Enum.to_list(56_460..56_465) do
      {:ok, beacon} = Store.get(:spells, id)
      assert [row] = rows(id)
      assert {Map.get(row, :param00), beacon.max_range} == {40.0, 40.0}

      assert Enum.map(Caster.telegraphs(beacon, thrower, point), & &1.position) == [@pos],
             "Spell4 #{id}: the range ring moved to the point"
    end
  end

  test "a reticle circle narrower than the range moves: Orbital Laser (39 m of 100) and Loftite Launch (20 m of 30)" do
    thrower = player(0x2000_0001, 1, @pos)
    point = at(25.0)

    for id <- [40_557, 88_667] do
      {:ok, spell} = Store.get(:spells, id)
      assert [_ | _] = Enum.filter(rows(id), &reticle?/1)

      for {row, t} <- Enum.zip(rows(id), Caster.telegraphs(spell, thrower, point)),
          reticle?(row) do
        assert t.position == point,
               "Spell4 #{id}, row #{Map.get(row, :id)}: #{inspect(t.position)}"
      end
    end
  end

  test "the warplot Orbital Laser's three circles are at the point, none at the caster" do
    {:ok, laser} = Store.get(:spells, 40_557)
    thrower = player(0x2000_0001, 1, @pos)
    point = at(60.0)

    telegraphs = Caster.telegraphs(laser, thrower, point)
    assert length(telegraphs) == 3

    assert Enum.all?(telegraphs, &(&1.position == point)),
           inspect(Enum.map(telegraphs, & &1.position))
  end

  # What a client is shown of a cast: the entries of its ServerSpellGo that name `guid` with an effect on it
  # (a damage result, a Fluff or a signal row).
  defp go_entries(actions, guid) do
    for {:to_all, :server_spell_go, bin} <- actions,
        entry <- Decode.go(bin).targets,
        entry.unit_id == guid,
        entry.effects != [],
        do: entry
  end

  # The same, as a short text for a failure: every Go's unit and effect ids, and the kinds of the other actions.
  defp go_summary(actions) do
    gos =
      for {:to_all, :server_spell_go, bin} <- actions,
          do:
            for(
              t <- Decode.go(bin).targets,
              do: {t.unit_id, Enum.map(t.effects, & &1.spell4_effect_id)}
            )

    inspect(%{
      gos: gos,
      others: for(a <- actions, is_tuple(a), do: elem(a, 0)) |> Enum.frequencies()
    })
  end

  test "a unit inside two of a ground cast's circles at the point is hit exactly once" do
    caster = player(0x2000_0001, 1, @pos)
    target = creature(0x4000_0021, at(15.0), @hostile, 22_373)

    # Tether Mine (38860: rows 1962, flag 2, and 1961, the reticle, both 5 m at the point) and Eldan EMP (31906:
    # 2766 and 2767, 4 m). Before the reticle row moved, only one of them held a unit at the point.
    for id <- [38_860, 31_906] do
      {:ok, spell} = Store.get(:spells, id)
      {_state, actions} = run(id, caster, [target], at(15.0))

      at_point =
        Enum.filter(Caster.telegraphs(spell, caster, at(15.0)), &(&1.position == at(15.0)))

      assert length(at_point) >= 2, "Spell4 #{id}: fewer than two circles at the point"

      assert length(go_entries(actions, target.guid)) == 1, "Spell4 #{id}: #{go_summary(actions)}"
    end
  end

  test "a potion thrown 15 m away hits the unit at the point once and not the unit beside the thrower" do
    caster = player(0x2000_0001, 1, @pos)
    at_point = creature(0x4000_0021, at(15.0), @hostile, 22_373)
    beside = creature(0x4000_0022, at(2.0), @hostile, 22_374)

    {_state, actions} = run(35_169, caster, [at_point, beside], at(15.0))
    assert length(go_entries(actions, at_point.guid)) == 1, go_summary(actions)
    assert go_entries(actions, beside.guid) == [], go_summary(actions)
  end
end
