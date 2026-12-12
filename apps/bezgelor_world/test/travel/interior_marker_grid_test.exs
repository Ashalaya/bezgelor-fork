defmodule BezgelorWorld.Travel.InteriorMarkerGridTest do
  @moduledoc """
  The interior-marker search of `BezgelorProtocol.WorldZone` (`interior_at/3`, run every 2 m a
  player walks, and `marker_here?/3`) looks only at the markers near the player, and answers as a
  search of every marker of the world does (the reference below).
  """
  use ExUnit.Case, async: false

  alias BezgelorData.{Store, ZoneMap}
  alias BezgelorProtocol.WorldZone

  @worlds [22, 51]

  defp locations(world_id) do
    for l <- Store.get_world_locations_for_world(world_id),
        is_integer(l.worldZoneId) and l.worldZoneId > 0,
        do: {l.position0, l.position1, l.position2, l.worldZoneId}
  end

  defp in_zone?(world_zone_id, zone_id),
    do: world_zone_id == zone_id or zone_id in WorldZone.ancestors(world_zone_id)

  # The search of every zoned marker of the world, as `marker_here?/3` made it.
  defp full_marker_here?(locations, zone_id, {px, py, pz}) do
    zoned =
      for {x, y, z, zone} <- locations,
          do: {:math.sqrt((x - px) ** 2 + (y - py) ** 2 + (z - pz) ** 2), zone}

    Enum.any?(zoned, fn {d, zone} -> d <= 10.0 and in_zone?(zone, zone_id) end) or
      case Enum.min_by(zoned, &elem(&1, 0), fn -> nil end) do
        {d, zone} -> d <= 40.0 and in_zone?(zone, zone_id)
        nil -> false
      end
  end

  defp full_markers(world_id) do
    for {x, y, z, zone} <- locations(world_id),
        {:ok, map_zone} <- [ZoneMap.zone_at(world_id, {x, y, z})] do
      {x, y, z, zone, map_zone, zone != map_zone and zone not in WorldZone.ancestors(map_zone)}
    end
  end

  defp full_interior_at(markers, {px, py, pz}, map_zone) do
    nearest =
      Enum.min_by(
        markers,
        fn {x, y, z, _, _, _} -> (x - px) ** 2 + (y - py) ** 2 + (z - pz) ** 2 end,
        fn -> nil end
      )

    with {x, y, z, zone, ^map_zone, true} <- nearest,
         true <- (x - px) ** 2 + (y - py) ** 2 + (z - pz) ** 2 <= 40.0 ** 2,
         true <- abs(y - py) <= 15.0 do
      {:ok, zone}
    else
      _ -> :none
    end
  end

  # Places about the world's markers: on them, around them out to 60 m (past the 40 m reach and the
  # 40 m grid squares' edges), and on square corners.
  defp places(locations, every) do
    :rand.seed(:exsss, {1, 2, 3})
    spread = fn reach -> (:rand.uniform() * 2 - 1) * reach end
    snap = fn v -> Float.floor(v / 40.0) * 40.0 end

    for {{x, y, z, zone}, i} <- Enum.with_index(locations),
        rem(i, every) == 0,
        position <- [
          {x, y, z},
          {x + spread.(60.0), y + spread.(20.0), z + spread.(60.0)},
          {x + spread.(12.0), y + spread.(4.0), z + spread.(12.0)},
          {snap.(x), y, snap.(z)},
          {x + 40.0, y, z},
          {x, y, z - 40.0}
        ],
        do: {position, zone}
  end

  test "marker_here? answers as the search of every marker does" do
    for world <- @worlds do
      all = locations(world)
      assert length(all) > 1_000

      results =
        for {position, zone} <- places(all, 97) do
          expected = full_marker_here?(all, zone, position)

          assert WorldZone.marker_here?(world, zone, position) == expected,
                 "world #{world} zone #{zone} at #{inspect(position)}"

          expected
        end

      assert true in results and false in results
    end
  end

  @tag :terrain
  test "interior_at answers as the search of every marker does" do
    for world <- @worlds, ZoneMap.available?(world) do
      :persistent_term.erase({WorldZone, :zoned_markers, world})
      markers = full_markers(world)
      all = locations(world)
      # Every interior marker, so that some answers are interiors, and a spread of the rest.
      interiors = for {x, y, z, zone, map_zone, true} <- markers, do: {{x, y + 2.0, z}, zone, map_zone}

      spread =
        for {position, zone} <- places(all, 97),
            {:ok, map_zone} <- [ZoneMap.zone_at(world, position)],
            do: {position, zone, map_zone}

      results =
        for {position, _zone, map_zone} <- Enum.take_every(interiors, 11) ++ spread do
          expected = full_interior_at(markers, position, map_zone)

          assert WorldZone.interior_at(world, position, map_zone) == expected,
                 "world #{world} map zone #{map_zone} at #{inspect(position)}"

          expected
        end

      assert :none in results
      assert Enum.any?(results, &match?({:ok, _}, &1))
    end
  end

  defp reductions(fun) do
    {:reductions, before} = Process.info(self(), :reductions)
    for _ <- 1..20, do: fun.()
    {:reductions, now} = Process.info(self(), :reductions)
    div(now - before, 20)
  end

  test "marker_here? does not walk every marker of the world" do
    all = locations(51)
    {x, y, z, zone} = Enum.at(all, 100)
    position = {x + 3.0, y, z + 3.0}
    WorldZone.marker_here?(51, zone, position)

    near = reductions(fn -> WorldZone.marker_here?(51, zone, position) end)
    full = reductions(fn -> full_marker_here?(all, zone, position) end)

    assert near * 5 < full,
           "marker_here?: #{near} reductions a call, a search of all #{length(all)}: #{full}"
  end

  @tag :terrain
  test "interior_at does not walk every marker of the world" do
    if ZoneMap.available?(51) do
      :persistent_term.erase({WorldZone, :zoned_markers, 51})
      markers = full_markers(51)
      {x, y, z, _, map_zone, _} = Enum.at(markers, 100)
      position = {x + 3.0, y, z + 3.0}
      WorldZone.interior_at(51, position, map_zone)

      near = reductions(fn -> WorldZone.interior_at(51, position, map_zone) end)
      full = reductions(fn -> full_interior_at(markers, position, map_zone) end)

      assert near * 5 < full,
             "interior_at: #{near} reductions a call, a search of all #{length(markers)}: #{full}"
    end
  end
end
