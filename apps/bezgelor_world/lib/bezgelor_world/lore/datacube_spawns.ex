defmodule BezgelorWorld.Lore.DatacubeSpawns do
  @moduledoc """
  Datacubes the world capture has no unit of, stood at the place the client gives them.

  A `Datacube` row of type 0 (a plain datacube) names a WorldLocation2 (`worldLocation2Id`); the
  Creature2 row whose `datacubeId` is that datacube is the object a player picks it up from
  (`BezgelorData.Lore.creature_datacube/1`). The captured datacubes stand on their WorldLocation2:
  of the 191 captured in the world of their location, 187 lie within 0.1 m of it. Where the capture
  has no spawn of a datacube's unit in any world, the zone spawns it there (derived: the position is
  the client's; its facing, 0, and its respawn time, the captured datacubes' 300 s, are ours). When
  this was written that was 42 datacubes in 6 worlds, among them "Manual Override" in Levian Bay
  (Creature2 26960, report 2520).

  Left out: tales (type 1, several parts, one location) and journal entries (type 2, which have no
  location), a datacube with no location or with more than one unit, and a unit the capture or the
  designed spawns already place anywhere, and the units of `@placed_by_script`.

  docs/design/designed-values.md, "Datacubes the capture lacks".
  """

  alias BezgelorData.{Lore, Store}

  # The captured datacubes' entity type (Creature2 CreationTypeEnum 10) and respawn time.
  @entity_type 10
  @respawn_ms 300_000

  # Datacube units a map script spawns elsewhere, left to that script: "DATACUBE: Decelerated
  # Gestation" (Creature2 22286, Datacube 52, Northern Wilds' Coldburrow Cavern).
  @placed_by_script [22_286]

  @doc "Spawn definitions of the uncaptured datacubes whose WorldLocation2 is in `world_id`."
  @spec spawn_defs(non_neg_integer()) :: [map()]
  def spawn_defs(world_id), do: Map.get(all(), world_id, [])

  @doc """
  Build the table now, before the zones start (`BezgelorWorld.Zone.Manager.initialize_zones/0`), so
  that no zone builds it. The build reads every world's spawns (`Store.get_all_spawn_zones/0`), which
  are copied whole to the reader, and a zone that rests while empty keeps that garbage: at the 1.2.3
  start every zone loading together built it, and two idle zones held about 1 GB each for the day.
  """
  @spec warm() :: :ok
  def warm do
    all()
    :ok
  end

  @doc "Every world's uncaptured datacubes: `%{world_id => [spawn_def]}`."
  @spec all() :: %{non_neg_integer() => [map()]}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        # One build at a time: a caller that waited takes the table the first one kept.
        :global.trans(
          {__MODULE__, self()},
          fn ->
            case :persistent_term.get({__MODULE__, :all}, nil) do
              nil ->
                defs = build()
                # Static data not loaded yet: don't cache an empty answer.
                if defs != %{}, do: :persistent_term.put({__MODULE__, :all}, defs)
                defs

              defs ->
                defs
            end
          end,
          [node()]
        )

      defs ->
        defs
    end
  end

  defp build do
    units = units_by_datacube()

    case units do
      empty when map_size(empty) == 0 ->
        %{}

      units ->
        placed = placed_creatures()

        for %{datacubeTypeEnum: type, worldLocation2Id: location_id} = cube <- Lore.datacubes(),
            type == Lore.type_datacube(),
            is_integer(location_id) and location_id > 0,
            [unit] <- [Map.get(units, cube.id, [])],
            not MapSet.member?(placed, unit),
            unit not in @placed_by_script,
            {:ok, location} <- [Store.get_world_location(location_id)] do
          spawn_def(unit, cube, location)
        end
        |> Enum.group_by(& &1.world_id)
    end
  end

  defp spawn_def(unit, cube, location) do
    %{
      world_id: location.worldId,
      entity_type: @entity_type,
      creature_id: unit,
      quest_checklist_idx: nil,
      position: [location.position0 * 1.0, location.position1 * 1.0, location.position2 * 1.0],
      rotation: [0.0, 0.0, 0.0],
      area_id: location.worldZoneId || 0,
      display_info: 0,
      outfit_info: 0,
      faction1: nil,
      faction2: nil,
      respawn_time_ms: @respawn_ms,
      patrol_path_id: nil,
      designed: true,
      label: "datacube #{cube.id} at WorldLocation2 #{location.id}"
    }
  end

  # `%{datacube_id => [creature_id]}` of the Creature2 rows that unlock a datacube.
  defp units_by_datacube do
    Store.list(:creature_datacubes)
    |> Enum.filter(&(is_integer(&1.datacubeId) and &1.datacubeId > 0))
    |> Enum.group_by(& &1.datacubeId, & &1.id)
  end

  # Every creature the capture (units and objects) or the designed spawns place, in any world.
  defp placed_creatures do
    captured =
      for zone <- Store.get_all_spawn_zones(),
          s <- Map.get(zone, :creature_spawns, []) ++ Map.get(zone, :object_spawns, []),
          do: s.creature_id

    designed =
      for {_world, defs} <- BezgelorWorld.DesignedSpawns.all(), d <- defs, do: d.creature_id

    MapSet.new(captured ++ designed)
  end
end
