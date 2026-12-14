defmodule BezgelorWorld.Spell.AoeTargetsLightTest do
  @moduledoc """
  `Spell.AoeTargets.select/4` (a cast placed at a point with no telegraph: Esper Crush round its
  target, a ground cast, a trap's spell) tests each unit near the point on its guid, position, hit
  radius and field-unit flag before it is built whole (`units_near_where`, as the zone gives it).
  It must take the units the search over whole units took (the code before this change, kept in
  `Test.LightTargets.old_aoe_select/4`): the same units, in the same order, with the same cap, for every shape, range,
  target selection and whom the spell is for. Only the units that pass the shape test are built.

  The constraint rows are made up (`Test.LightTargets`, Spell4 ids above 990 million), so no client
  tables are needed.
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.AoeTargets
  alias BezgelorWorld.Test.LightTargets

  @search_margin 20.0
  @first_spell 990_000_001
  @spells 96

  setup_all do
    {_ids, cleanup} = LightTargets.insert_aoe_spells(@first_spell, @spells, 1)
    on_exit(cleanup)
    :ok
  end

  defp old_select(cast, caster, world, can_hurt),
    do: LightTargets.old_aoe_select(cast, caster, world, can_hurt)

  # -- random units and worlds ------------------------------------------------------------------

  defp random_units(centre) do
    n = Enum.random([0, 1, 3, 8, 20, 50, 120])

    for i <- 1..n//1 do
      player? = :rand.uniform() < 0.3
      health = Enum.random([0, 1, 250, 600, 1000])
      {cx, cy, cz} = centre
      d = :rand.uniform() * 45.0
      a = :rand.uniform() * 2 * :math.pi()

      unit = %{
        guid: if(player?, do: 0x2000_0000 + i, else: 0x4000_0000 + i),
        type: if(player?, do: :player, else: :creature),
        position:
          {cx + d * :math.cos(a), cy + (:rand.uniform() - 0.5) * 6.0, cz + d * :math.sin(a)},
        rotation: {:rand.uniform() * 6.0, 0.0, 0.0},
        hit_radius: Enum.random([0.5, 1.0, 1.0, 1.2, 2.0, 3.5]),
        faction: Enum.random([166, 167, 171]),
        level: 10,
        health: health,
        max_health: Enum.random([health, 1000]),
        alive?: health > 0
      }

      # A player's unit has no field-unit flag; a creature's says whether it is a ground cast's unit.
      if player?, do: unit, else: Map.put(unit, :field_unit?, :rand.uniform() < 0.1)
    end
  end

  defp light(u), do: Map.take(u, [:guid, :position, :hit_radius, :field_unit?])

  # Units are "built" by copying them: the counter says how many were.
  defp build(u, built) do
    :counters.add(built, 1, 1)
    Map.new(u)
  end

  defp in_reach?(at, u, r), do: Telegraph.distance(at, u.position) <= r

  # The search over whole units: every unit in reach, built, in the units' order.
  defp whole_world(units, built) do
    %{units_near: fn at, r -> for u <- units, in_reach?(at, u, r), do: build(u, built) end}
  end

  # The zone's way: each unit in reach tested light, and only those kept built.
  defp light_world(units, built) do
    %{
      units_near: fn _at, _r -> flunk("units_near called: the search built every unit") end,
      units_near_where: fn at, r, keep? ->
        for u <- units, in_reach?(at, u, r), keep?.(light(u)), do: build(u, built)
      end
    }
  end

  defp random_case(i) do
    centre = {500.0 + :rand.uniform() * 10.0, 20.0, 500.0 + :rand.uniform() * 10.0}
    units = random_units(centre)

    caster =
      case {units, rem(i, 3)} do
        {[_ | _], 0} ->
          Enum.random(units)

        _ ->
          %{
            guid: 0x2000_FFFF,
            type: :player,
            position: centre,
            rotation: if(rem(i, 5) == 0, do: nil, else: {:rand.uniform() * 6.3 - 3.15, 0.0, 0.0}),
            faction: 166,
            health: 500,
            max_health: 500,
            alive?: true
          }
      end

    point =
      case rem(i, 4) do
        0 ->
          caster.position

        _ ->
          {elem(centre, 0) + :rand.uniform() * 8.0 - 4.0, 20.0,
           elem(centre, 2) + :rand.uniform() * 8.0 - 4.0}
      end

    spell4 = %{
      id: @first_spell + rem(i, @spells),
      base_spell_id:
        Enum.random([
          0,
          LightTargets.base_foes(),
          LightTargets.base_foes(),
          LightTargets.base_allies()
        ])
    }

    %{units: units, caster: caster, cast: %{ground_position: point, spell4: spell4}}
  end

  defp can_hurt(unit, caster),
    do: unit.alive? and unit.health > 0 and Map.get(unit, :faction) != Map.get(caster, :faction)

  # The three answers, each after the same random seed (Random selection shuffles).
  defp answers(%{units: units, caster: caster, cast: cast}, i) do
    run = fn f ->
      built = :counters.new(1, [])
      :rand.seed(:exsss, {i, 7, 3})
      result = f.(built)
      {result, :counters.get(built, 1)}
    end

    {old, old_built} =
      run.(&old_select(cast, caster, whole_world(units, &1), fn u, c -> can_hurt(u, c) end))

    {whole, _} =
      run.(
        &AoeTargets.select(cast, caster, whole_world(units, &1), fn u, c -> can_hurt(u, c) end)
      )

    {new, new_built} =
      run.(
        &AoeTargets.select(cast, caster, light_world(units, &1), fn u, c -> can_hurt(u, c) end)
      )

    %{old: old, whole: whole, new: new, old_built: old_built, new_built: new_built}
  end

  # The units the shape takes before whom the spell is for and its cap: what should be built.
  defp shape_kept(%{units: units, caster: caster, cast: cast}) do
    reach =
      Enum.filter(
        units,
        &in_reach?(cast.ground_position, &1, max_range(%{cast: cast}) + @search_margin)
      )

    LightTargets.aoe_shape_kept(cast, caster, reach)
  end

  test "select takes the units the old search took, in the same order and cap, on random units and shapes" do
    :rand.seed(:exsss, {1, 2, 3})

    stats =
      for i <- 1..3_000 do
        c = random_case(i)
        a = answers(c, i)

        assert a.new == a.old, "case #{i}: #{inspect(c.cast)}"
        assert a.whole == a.old, "case #{i}: #{inspect(c.cast)}"

        constraints = Store.spell4_aoe_target_constraints(c.cast.spell4.id)
        kept = length(shape_kept(c))

        {length(a.new), kept, constraints.targetCount, constraints.targetSelection,
         constraints.angle, AoeTargets.disposition(c.cast.spell4)}
      end

    # The cases cover: nothing taken, several taken, the cap cutting the list, each selection,
    # arcs, and spells for foes, allies and anyone.
    assert Enum.any?(stats, &(elem(&1, 0) == 0))
    assert Enum.any?(stats, &(elem(&1, 0) > 3))

    assert Enum.any?(stats, fn {taken, kept, count, _, _, _} ->
             count > 0 and kept > count and taken == count
           end)

    for s <- [0, 1, 2, 3, 4, 5, 7, nil],
        do: assert(Enum.any?(stats, &(elem(&1, 3) == s and elem(&1, 0) > 1)))

    assert Enum.any?(stats, &(elem(&1, 4) == 90.0 and elem(&1, 0) > 0))

    for d <- [:foes, :allies, :any],
        do: assert(Enum.any?(stats, &(elem(&1, 5) == d and elem(&1, 0) > 0)))
  end

  test "only the units inside the shape are built whole; the old search built every unit in reach" do
    :rand.seed(:exsss, {4, 5, 6})

    totals =
      for i <- 1..1_500, reduce: {0, 0} do
        {old_total, new_total} ->
          c = random_case(i)
          a = answers(c, i)
          kept = length(shape_kept(c))

          in_reach =
            Enum.count(
              c.units,
              &in_reach?(c.cast.ground_position, &1, max_range(c) + @search_margin)
            )

          assert a.new_built == kept, "case #{i}"
          assert a.old_built == in_reach, "case #{i}"
          {old_total + a.old_built, new_total + a.new_built}
      end

    {old_total, new_total} = totals
    assert new_total < old_total / 2, "built #{new_total} of #{old_total}"
  end

  test "units exactly on the ring's edges: the same units as the old search" do
    # A ring from 4 m to 8 m (plus each unit's hit radius), round a point on the metre grid.
    id = 990_099_001

    :ets.insert(
      :bezgelor_data_spell4_aoe_targets,
      {id, %{id: id, spell4AoeTargetConstraintsId: id}}
    )

    :ets.insert(
      :bezgelor_data_spell4_aoe_target_constraints,
      {id,
       %{id: id, angle: 360.0, minRange: 4.0, maxRange: 8.0, targetCount: 0, targetSelection: 1}}
    )

    on_exit(fn ->
      :ets.delete(:bezgelor_data_spell4_aoe_targets, id)
      :ets.delete(:bezgelor_data_spell4_aoe_target_constraints, id)
    end)

    point = {100.0, 0.0, 100.0}

    units =
      for {d, i} <- Enum.with_index([3.0, 4.0, 5.0, 8.0, 9.0, 9.5, 10.0]) do
        %{
          guid: 0x4000_0100 + i,
          type: :creature,
          position: {100.0 + d, 0.0, 100.0},
          hit_radius: 1.0,
          field_unit?: false,
          faction: 171,
          health: 100,
          max_health: 100,
          alive?: true
        }
      end

    caster = %{guid: 0x2000_0001, position: point, faction: 166}
    cast = %{ground_position: point, spell4: %{id: id, base_spell_id: 0}}
    old = old_select(cast, caster, whole_world(units, :counters.new(1, [])), &can_hurt/2)
    new = AoeTargets.select(cast, caster, light_world(units, :counters.new(1, [])), &can_hurt/2)

    assert new == old
    # 4 m (the inner edge) and 9 m (8 m plus the 1 m hit radius) are in; 3, 9.5 and 10 m out.
    assert Enum.map(new, &elem(&1.position, 0)) == [104.0, 105.0, 108.0, 109.0]
  end

  test "a world without units_near_where filters units_near: the same units" do
    :rand.seed(:exsss, {9, 9, 9})

    for i <- 1..500 do
      c = random_case(i)
      :rand.seed(:exsss, {i, 1, 1})

      whole =
        AoeTargets.select(
          c.cast,
          c.caster,
          whole_world(c.units, :counters.new(1, [])),
          &can_hurt/2
        )

      :rand.seed(:exsss, {i, 1, 1})
      old = old_select(c.cast, c.caster, whole_world(c.units, :counters.new(1, [])), &can_hurt/2)
      assert whole == old
    end
  end

  test "a cast without a point, or a spell without constraints, takes no unit and searches nothing" do
    units = random_units({0.0, 0.0, 0.0})
    caster = %{guid: 1, position: {0.0, 0.0, 0.0}}
    world = light_world(units, :counters.new(1, []))

    assert AoeTargets.select(%{spell4: %{id: @first_spell}}, caster, world, &can_hurt/2) == []

    assert AoeTargets.select(
             %{ground_position: {0.0, 0.0, 0.0}, spell4: %{id: 1_234_567_890}},
             caster,
             world,
             &can_hurt/2
           ) == []
  end

  defp max_range(c), do: Store.spell4_aoe_target_constraints(c.cast.spell4.id).maxRange
end
