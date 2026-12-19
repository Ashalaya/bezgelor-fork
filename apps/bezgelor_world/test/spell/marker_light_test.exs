defmodule BezgelorWorld.Spell.MarkerLightTest do
  @moduledoc """
  False Retreat's Return finds the caster's marker (`Spell.Caster.marker/4`): the nearest living
  unit of the marker's creature that the caster owns, within the Return's range. Its search tests
  the units near on their position before building them whole (`units_near_where`), and must find
  the marker the search over whole units found (main before the change, kept here as
  `old_marker/4`), on random units, owners, ranges and ties; it builds only the units in range.
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Spell.Caster

  @search_margin 20.0

  # Main's search in `with_marker/5`, word for word.
  defp old_marker(world, unit, id, range) do
    world.units_near.(unit.position, range + @search_margin)
    |> Enum.filter(fn u ->
      Map.get(u, :creature_id) == id and Map.get(u, :owner_guid) == unit.guid and
        Map.get(u, :alive?, true) and
        Telegraph.distance(unit.position, u.position) <= range
    end)
    |> Enum.min_by(&Telegraph.distance(unit.position, &1.position), fn -> nil end)
  end

  @caster_guid 0x2000_0001

  defp random_units do
    for i <- 1..Enum.random([0, 1, 4, 12, 40, 150])//1 do
      # Positions on a one-metre grid, so units tie on distance.
      x = 100.0 + Enum.random(-30..30)
      z = 100.0 + Enum.random(-30..30)

      unit = %{
        guid: 0x4000_0000 + i,
        type: :creature,
        position: {x, :rand.uniform() * 4.0, z},
        hit_radius: Enum.random([0.5, 1.0, 2.0]),
        field_unit?: :rand.uniform() < 0.05,
        creature_id: Enum.random([70_001, 70_001, 70_002, 70_003])
      }

      unit =
        case Enum.random([:caster, :caster, :other, :none]) do
          :caster -> Map.put(unit, :owner_guid, @caster_guid)
          :other -> Map.put(unit, :owner_guid, 0x2000_0002)
          :none -> unit
        end

      case Enum.random([:alive, :dead, :absent]) do
        :alive -> Map.put(unit, :alive?, true)
        :dead -> Map.put(unit, :alive?, false)
        :absent -> unit
      end
    end
  end

  defp build(u, built) do
    :counters.add(built, 1, 1)
    Map.new(u)
  end

  defp in_reach?(at, u, r), do: Telegraph.distance(at, u.position) <= r

  defp whole_world(units, built),
    do: %{units_near: fn at, r -> for u <- units, in_reach?(at, u, r), do: build(u, built) end}

  defp light_world(units, built) do
    %{
      units_near: fn _at, _r -> flunk("units_near called: the search built every unit") end,
      units_near_where: fn at, r, keep? ->
        for u <- units,
            in_reach?(at, u, r),
            keep?.(Map.take(u, [:guid, :position, :hit_radius, :field_unit?])),
            do: build(u, built)
      end
    }
  end

  test "the light search finds the marker the old search found, building only the units in range" do
    :rand.seed(:exsss, {3, 1, 4})

    {found, missing, ties, old_total, new_total} =
      for i <- 1..5_000, reduce: {0, 0, 0, 0, 0} do
        {found, missing, ties, old_total, new_total} ->
          units = random_units()
          caster = %{guid: @caster_guid, position: {100.0 + Enum.random(-10..10), 1.0, 100.0}}
          id = Enum.random([70_001, 70_002, 70_009])
          range = Enum.random([3.0, 8.0, 15.0, 25.0, 40.0])

          old_built = :counters.new(1, [])
          new_built = :counters.new(1, [])
          whole_built = :counters.new(1, [])
          old = old_marker(whole_world(units, old_built), caster, id, range)
          new = Caster.marker(light_world(units, new_built), caster, id, range)
          whole = Caster.marker(whole_world(units, whole_built), caster, id, range)

          assert new == old, "case #{i}"
          assert whole == old, "case #{i}"

          in_range = Enum.count(units, &in_reach?(caster.position, &1, range))
          in_reach = Enum.count(units, &in_reach?(caster.position, &1, range + @search_margin))
          assert :counters.get(new_built, 1) == in_range, "case #{i}"
          assert :counters.get(old_built, 1) == in_reach, "case #{i}"

          candidates =
            Enum.filter(units, fn u ->
              u.creature_id == id and Map.get(u, :owner_guid) == @caster_guid and
                Map.get(u, :alive?, true) and in_reach?(caster.position, u, range)
            end)

          nearest =
            candidates
            |> Enum.map(&Telegraph.distance(caster.position, &1.position))
            |> Enum.min(fn -> nil end)

          tie? =
            nearest != nil and
              Enum.count(
                candidates,
                &(Telegraph.distance(caster.position, &1.position) == nearest)
              ) > 1

          {found + if(old, do: 1, else: 0), missing + if(old, do: 0, else: 1),
           ties + if(tie?, do: 1, else: 0), old_total + :counters.get(old_built, 1),
           new_total + :counters.get(new_built, 1)}
      end

    # Markers found and not found, and nearest markers that tie (the first one near wins).
    assert found > 500
    assert missing > 500
    assert ties > 5
    assert new_total < old_total
  end

  test "two markers at the same distance: both searches take the one listed first" do
    caster = %{guid: @caster_guid, position: {100.0, 0.0, 100.0}}

    marker = fn guid, position ->
      %{
        guid: guid,
        position: position,
        hit_radius: 1.0,
        creature_id: 70_001,
        owner_guid: @caster_guid
      }
    end

    a = marker.(0x4000_0001, {104.0, 0.0, 100.0})
    b = marker.(0x4000_0002, {100.0, 3.0, 96.0})
    far = marker.(0x4000_0003, {130.0, 0.0, 100.0})

    for units <- [[a, b, far], [b, a, far], [far, b, a]] do
      old = old_marker(whole_world(units, :counters.new(1, [])), caster, 70_001, 10.0)
      new = Caster.marker(light_world(units, :counters.new(1, [])), caster, 70_001, 10.0)
      assert new == old
      assert new.guid == hd(Enum.reject(units, &(&1 == far))).guid
    end
  end

  test "a world without units_near finds no marker" do
    assert Caster.marker(%{}, %{guid: 1, position: {0.0, 0.0, 0.0}}, 70_001, 10.0) == nil
  end
end
