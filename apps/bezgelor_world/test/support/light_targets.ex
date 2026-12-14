defmodule BezgelorWorld.Test.LightTargets do
  @moduledoc """
  For the tests (and the timing script) that hold the light-first target searches to the searches
  over whole units they replaced: a running zone's state with players and creatures round a point,
  made-up area constraint rows, and the area search as it was (`old_aoe_select/4`, main before the
  change, kept word for word).
  """

  alias BezgelorCore.{Entity, Telegraph}
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AoeTargets, FieldUnit, Prerequisite, SupportEffects}
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}

  @search_margin 20.0

  # Spell4Base and Spell4TargetMechanic rows whose flags say "foes" (0x10) and "allies" (0x08).
  @base_foes 990_100_001
  @base_allies 990_100_002
  @mechanic_foes 990_200_001
  @mechanic_allies 990_200_002

  def base_foes, do: @base_foes
  def base_allies, do: @base_allies

  def around({x, y, z}, distance, angle),
    do: {x + distance * :math.cos(angle), y, z + distance * :math.sin(angle)}

  @doc """
  A running zone's state, taken out of its process, with `players` players and `creatures`
  creatures placed at random within `radius` of `centre`. Players are Exile (166) or Dominion
  (167); creatures are hostile (171) or friendly to a side, and one in ten is a corpse, one in ten
  a ground cast's field unit. Needs the database (`Instance.enter`).
  """
  def zone_state(opts) do
    players = Keyword.get(opts, :players, 8)
    creatures = Keyword.get(opts, :creatures, 40)
    radius = Keyword.get(opts, :radius, 12.0)
    centre = Keyword.get(opts, :centre, {100.0, 0.0, 100.0})
    spread = if Keyword.get(opts, :even, false), do: &:math.sqrt/1, else: & &1
    :rand.seed(:exsss, {Keyword.get(opts, :seed, 1), 11, 13})

    world_id = 968_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    for i <- 1..players//1 do
      faction = Enum.at([166, 167], rem(i, 2))

      entity = %Entity{
        guid: 0x2000_0000 + i,
        type: :player,
        name: "Tester#{i}",
        level: 20,
        position:
          around(centre, spread.(:rand.uniform()) * radius, :rand.uniform() * 2 * :math.pi()),
        rotation: {:rand.uniform() * 6.0, 0.0, 0.0},
        health: Enum.random([0, 300, 900]),
        max_health: 900
      }

      character = %BezgelorDb.Schema.Character{
        id: 4800 + i,
        name: "Tester#{i}",
        class: rem(i, 6) + 1,
        race: 1,
        level: 20,
        total_xp: 40_000,
        faction_id: faction
      }

      connection = spawn_link(fn -> Process.sleep(:infinity) end)
      :ok = Instance.enter({world_id, 1}, entity, character, connection)
    end

    state = :sys.get_state(Instance.via_tuple(world_id, 1))
    InstanceSupervisor.stop_instance(world_id, 1)

    cs =
      Enum.reduce(1..creatures//1, Creatures.new(1), fn i, cs ->
        p = around(centre, spread.(:rand.uniform()) * radius, :rand.uniform() * 2 * :math.pi())
        {{:ok, guid}, cs} = Creatures.spawn(cs, rem(i, 3) + 1, p)
        faction = Enum.at([171, 166, 167], rem(i, 3))

        Creatures.update(cs, guid, fn c ->
          c = %{c | entity: %{c.entity | faction: faction}}

          c =
            Map.update(
              c,
              :spawn_def,
              nil,
              &(&1 && Map.merge(&1, %{faction1: faction, faction2: faction}))
            )

          case rem(i, 10) do
            0 -> Map.put(c, :spawn_def, %{field_unit: %{spell4_id: 1}})
            1 -> %{c | entity: %{c.entity | health: 0}}
            _ -> c
          end
        end)
      end)

    %{state | zone_creatures: cs}
  end

  @doc """
  Puts `count` made-up spells from `first` into the area tables (random arcs, ranges, caps and
  selections; `nil` where the client leaves a field empty) and the foes/allies base rows. Returns
  the ids and a function that takes the rows out again.
  """
  def insert_aoe_spells(first, count, seed) do
    :rand.seed(:exsss, {seed, 26, 1214})

    rows =
      for id <- first..(first + count - 1) do
        constraints = %{
          id: id,
          angle: Enum.random([360.0, 360.0, 270.0, 180.0, 90.0, 45.0, 10.0, nil]),
          minRange: Enum.random([0.0, 0.0, 0.0, 1.5, 4.0, nil]),
          maxRange: Enum.random([2.0, 4.0, 5.0, 8.0, 12.0, 25.0, 40.0]),
          targetCount: Enum.random([0, 0, 1, 2, 3, 4, 5, 10]),
          targetSelection: Enum.random([0, 1, 1, 2, 3, 4, 5, 7, nil])
        }

        {{id, %{id: id, spell4AoeTargetConstraintsId: id}}, {id, constraints}}
      end

    :ets.insert(table(:spell4_aoe_targets), Enum.map(rows, &elem(&1, 0)))
    :ets.insert(table(:spell4_aoe_target_constraints), Enum.map(rows, &elem(&1, 1)))

    :ets.insert(table(:spell4_bases), [
      {@base_foes, %{id: @base_foes, spell4TargetMechanicId: @mechanic_foes}},
      {@base_allies, %{id: @base_allies, spell4TargetMechanicId: @mechanic_allies}}
    ])

    :ets.insert(table(:spell4_target_mechanics), [
      {@mechanic_foes, %{id: @mechanic_foes, flags: 0x10, targetType: 0}},
      {@mechanic_allies, %{id: @mechanic_allies, flags: 0x08, targetType: 0}}
    ])

    cleanup = fn ->
      for {{id, _}, _} <- rows do
        :ets.delete(table(:spell4_aoe_targets), id)
        :ets.delete(table(:spell4_aoe_target_constraints), id)
      end

      :ets.delete(table(:spell4_bases), @base_foes)
      :ets.delete(table(:spell4_bases), @base_allies)
      :ets.delete(table(:spell4_target_mechanics), @mechanic_foes)
      :ets.delete(table(:spell4_target_mechanics), @mechanic_allies)
    end

    {Enum.to_list(first..(first + count - 1)), cleanup}
  end

  defp table(name), do: :"bezgelor_data_#{name}"

  # -- AoeTargets.select as it was (main before the change) -------------------------------------

  def old_aoe_select(
        %{ground_position: {_, _, _} = point, spell4: spell4} = cast,
        caster,
        world,
        can_hurt
      ) do
    case Store.spell4_aoe_target_constraints(spell4.id) do
      %{maxRange: max} = constraints when is_number(max) and max > 0 ->
        min = Map.get(constraints, :minRange) || 0.0
        angle = Map.get(constraints, :angle) || 360.0

        world
        |> units_near(point, max + @search_margin)
        |> Enum.filter(&(&1.guid != caster.guid and not FieldUnit.field_unit?(&1)))
        |> Enum.filter(fn u ->
          d = Telegraph.distance(point, u.position)

          d >= min and d <= max + (Map.get(u, :hit_radius) || 1.0) and
            in_arc?(point, u, caster, angle)
        end)
        |> choose(cast, caster, can_hurt, constraints)

      _ ->
        []
    end
  end

  def old_aoe_select(_cast, _caster, _world, _can_hurt), do: []

  defp choose(units, %{spell4: spell4} = cast, caster, can_hurt, constraints) do
    count = Map.get(constraints, :targetCount) || 0
    selection = Map.get(constraints, :targetSelection) || 1
    origin = origin(cast, caster)
    preferred = Store.spell4_aoe_preferred_target(spell4.id)
    disposition = AoeTargets.disposition(spell4)

    {first, rest} =
      units
      |> Enum.filter(&for?(disposition, &1, caster, can_hurt))
      |> Enum.split_with(&(preferred != nil and Prerequisite.met?(preferred, &1, caster)))

    (AoeTargets.order(first, selection, origin) ++ AoeTargets.order(rest, selection, origin))
    |> then(&if(count > 0, do: Enum.take(&1, count), else: &1))
  end

  defp for?(:foes, unit, caster, can_hurt), do: can_hurt.(Map.put(unit, :evading?, false), caster)
  defp for?(:allies, unit, caster, _can_hurt), do: SupportEffects.healable?(unit, caster)
  defp for?(:any, _unit, _caster, _can_hurt), do: true

  defp in_arc?(_point, _unit, _caster, angle) when angle >= 360, do: true

  defp in_arc?(point, unit, caster, angle) do
    yaw =
      case Map.get(caster, :rotation) do
        {yaw, _, _} when is_number(yaw) -> yaw
        _ -> 0.0
      end

    off = Telegraph.angle_to(point, unit.position) - yaw
    abs(:math.atan2(:math.sin(off), :math.cos(off))) * 180 / :math.pi() <= angle / 2
  end

  defp origin(%{ground_position: {_, _, _} = point}, _caster), do: point
  defp origin(_cast, caster), do: caster.position

  defp units_near(world, position, radius) do
    case Map.get(world, :units_near) do
      fun when is_function(fun, 2) -> fun.(position, radius)
      _ -> []
    end
  end

  @doc "The units the old search kept before whom the spell is for and its cap (what the new one builds)."
  def aoe_shape_kept(%{ground_position: point, spell4: spell4}, caster, units) do
    constraints = Store.spell4_aoe_target_constraints(spell4.id)
    max = constraints.maxRange
    min = Map.get(constraints, :minRange) || 0.0
    angle = Map.get(constraints, :angle) || 360.0

    Enum.filter(units, fn u ->
      d = Telegraph.distance(point, u.position)

      u.guid != caster.guid and not FieldUnit.field_unit?(u) and d >= min and
        d <= max + (Map.get(u, :hit_radius) || 1.0) and in_arc?(point, u, caster, angle)
    end)
  end
end
