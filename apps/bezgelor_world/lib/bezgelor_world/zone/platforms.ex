defmodule BezgelorWorld.Zone.Platforms do
  @moduledoc """
  Moving platforms: the captured Platform units (EntityType 11) that have a captured spline
  (`entity_splines.json`): elevators such as Exo-Site N22's and Walker's Bluff's, the Algoroc excavation's, the
  water geysers of Ellevar, Galeras's cargo lifters, Whitevale's ferry, tram and floating rocks, Grimvault's
  Eldan elevators and platforms. Player reports 1000, 1015, 1188, 1288, 1290: no lift at all, since the zone
  spawned Platform units only for the hand-written lift (`Zone.Lifts`).

  Each moves all the time along its spline. The client animates it from one SetPositionSpline command (spline,
  mode, speed, and where on it the unit is now, `BezgelorProtocol.CreatureMovement.platform_commands/2`), sent
  to each player the unit comes into view of; the server keeps the same clock, so its idea of where the unit is
  (who sees it, where a rider stands) holds.

  ## What is retail and what is ours

  The unit, its place, its spline and, for most, its mode are the capture's. A captured platform on the
  spline of a designed lift (`Zone.Lifts`: the Algoroc cliff's cars, the Celestion lifts) is not spawned: the
  lift is that unit, and both would stand at each end. A one-way spline (mode 0 or 3: Whitevale's ferry and the
  two skyboats) is run back and forth instead, since what restarted it in retail is not in the data. Platform units that are doors (`@doors`) are left out: a door swinging all day is not what
  their one-way spline is for. Where each platform is in its cycle starts at the point nearest its captured place
  when the zone loads (docs/design/designed-values.md, "Moving platforms").

  ## A platform a script sends off

  A script's spawn with `rail: spline_id` starts one more (`start/4`): it runs its spline once, from the start and at the
  time of the spline's nodes, turned as the nodes face, and stands at the end or where `{:halt_platform, who}` stops it
  (`halt/3`). What a script spawns `aboard` it (`board/5`) rides along: the client is told the unit stands on the
  platform (SetPlatform, then a position relative to it), and the zone's record of it goes where the platform goes. A
  player on it who does not move sends nothing, so the zone carries their position along too (`:rail_riders`). Hycrest
  Insurrection's Population Enforcement Carrier, with its guards, is the one user so far.

  Kept in the zone's state under `:platforms` (`%{guid => platform}`); the creature's state carries the same
  record under `:platform`.
  """

  alias BezgelorCore.{SpatialGrid, Spline}
  alias BezgelorData.Store
  alias BezgelorWorld.Zone.{Creatures, Lifts}

  @platform 11
  # "Exanite Door - M3182 - Grimvault" (53573): a Platform unit that is a door.
  @doors [53_573]
  @one_way [0, 3]
  @back_and_forth 6

  @type vec :: {float(), float(), float()}
  @type t :: %{
          required(:spline) => Spline.t(),
          required(:started) => integer(),
          required(:yaw) => float(),
          # Only of one a script sent off: the yaw at each point travelled, who is aboard, and how long it had run when
          # it was stopped.
          optional(:yaws) => [float()],
          optional(:aboard) => [non_neg_integer()],
          optional(:halted) => integer() | nil
        }

  @doc """
  The spawn definitions of `world_id`'s moving platforms, from the world's object spawns (`zone_data`): plain
  objects kept at their captured height, carrying their captured spline under `:platform_spline`.
  """
  @spec spawn_defs(non_neg_integer(), map()) :: [map()]
  def spawn_defs(world_id, zone_data) do
    lifts = lift_paths(world_id)

    for %{entity_type: @platform, creature_id: creature_id, position: [x, y, z]} = s <-
          Map.get(zone_data, :object_spawns, []),
        creature_id not in @doors,
        {:ok, spline} <- [Store.find_entity_spline(world_id, creature_id, {x, y, z})],
        {creature_id, spline.spline_id} not in lifts do
      Map.merge(s, %{
        plain: true,
        keep_height: true,
        platform_spline: spline,
        respawn_time_ms: 0,
        rotation: facing(spline, {x, y, z}) || Map.get(s, :rotation)
      })
    end
  end

  # `{creature, spline}` of each designed lift of the world (`Zone.Lifts`). A lift is the same unit as
  # the captured one on its path, moved by the zone on demand instead of all the time, and it rests at
  # the spline's start, which can be metres from where the capture parked the unit (2.9 m for the Algoroc
  # cliff's cars, 79 m for the Celestion silo lift): the overlap check (`Zone.SpawnOverlap`, 1 m) does not
  # see them as one, so the captured platform is not spawned at all, and the path says which it is.
  defp lift_paths(world_id) do
    for r <- Lifts.for_world(world_id), do: {r["creature_id"], r["spline"]}
  end

  @doc """
  The rotation (`[yaw, 0, 0]`) the spline of `config` gives a unit at `position`: the yaw of the facing
  quaternion of its node nearest there, nil without nodes. The client turns the unit by these facings
  (SetRotationSpline); the capture's own rotation is 0 for every moving platform. The Arboretum's parked
  lift shows the convention: its capture's rotation is its spline's facing to the digit (`Zone.Lifts`).
  """
  @spec facing(map(), vec()) :: [float()] | nil
  def facing(%{spline_id: spline_id}, position) do
    with {:ok, %{nodes: [_ | _] = nodes}} <- Store.get_spline(spline_id),
         %{facing1: qy, facing3: qw} when is_number(qy) and is_number(qw) <-
           Enum.min_by(nodes, &distance(&1, position)) do
      yaw = 2 * :math.atan2(qy, qw)
      [:math.atan2(:math.sin(yaw), :math.cos(yaw)), 0.0, 0.0]
    else
      _ -> nil
    end
  end

  def facing(_config, _position), do: nil

  defp distance(%{position0: nx, position1: ny, position2: nz}, {x, y, z}),
    do: (nx - x) ** 2 + (ny - y) ** 2 + (nz - z) ** 2

  @doc """
  Start the zone's platforms at `now` (the zone clock, ms): `{creatures, platforms}`, each platform's creature
  state carrying its record under `:platform`.
  """
  @spec index(Creatures.t(), integer()) :: {Creatures.t(), %{non_neg_integer() => t()}}
  def index(%Creatures{} = creatures, now) do
    creatures
    |> Creatures.list()
    |> Enum.reduce({creatures, %{}}, fn creature, {creatures, platforms} ->
      with %{} = config <- get_in(creature, [:spawn_def, :platform_spline]),
           {:ok, spline} <- build(config) do
        position = creature.spawn_position

        platform = %{
          spline: spline,
          started: now - trunc(Spline.elapsed_nearest(spline, position)),
          yaw: yaw(creature)
        }

        guid = creature.entity.guid

        {Creatures.update(
           creatures,
           guid,
           &place(Map.put(&1, :platform, platform), position(platform, now))
         ), Map.put(platforms, guid, platform)}
      else
        _ -> {creatures, platforms}
      end
    end)
  end

  @doc "The spline a captured platform moves on: its captured mode, a one-way one run back and forth."
  @spec build(map()) :: {:ok, Spline.t()} | :error
  def build(%{spline_id: spline_id, mode: mode, speed: speed}) do
    track(spline_id, if(mode in @one_way, do: @back_and_forth, else: mode), speed)
  end

  defp track(spline_id, mode, speed) do
    with {:ok, row} <- Store.get_spline(spline_id),
         nodes =
           Enum.map(row.nodes, fn n ->
             %{
               position: {n.position0, n.position1, n.position2},
               delay: n.delay || 0.0,
               frame_time: n.frame_time || 0.0
             }
           end),
         {:ok, spline} <- Spline.new(spline_id, nodes, row.spline_type || 1, mode, speed || -1.0) do
      {:ok, spline}
    else
      _ -> :error
    end
  end

  @doc "Where the platform is at `now`."
  @spec position(t(), integer()) :: vec()
  def position(%{spline: spline} = platform, now), do: Spline.position_at(spline, elapsed(platform, now))

  @doc "How long the platform has run at `now` (ms): not on once it was stopped."
  @spec elapsed(t(), integer()) :: non_neg_integer()
  def elapsed(%{halted: elapsed}, _now) when is_integer(elapsed), do: elapsed
  def elapsed(%{started: started}, now), do: max(0, now - started)

  @doc "The way the platform is turned at `now` (yaw)."
  @spec heading(t(), integer()) :: float()
  def heading(%{yaws: yaws, spline: spline} = platform, now) do
    u = Spline.offset_for_t(spline, Spline.t_at(spline, elapsed(platform, now)))

    [spline.depart, spline.arrive, yaws]
    |> Enum.zip()
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.find_value(List.last(yaws), fn [{from, _, a}, {_, to, b}] ->
      cond do
        u <= from -> a
        u < to -> a + (b - a) * (u - from) / (to - from)
        true -> nil
      end
    end)
  end

  def heading(%{yaw: yaw}, _now), do: yaw

  @doc "A rider's position relative to the platform as the zone's (as `Zone.Lifts.to_world/3`)."
  @spec to_world(t(), integer(), vec()) :: vec()
  def to_world(platform, now, relative) do
    from_platform(position(platform, now), heading(platform, now), relative)
  end

  defp to_relative(platform, now, {x, y, z}) do
    {px, py, pz} = position(platform, now)
    yaw = heading(platform, now)
    {sin, cos} = {:math.sin(yaw), :math.cos(yaw)}
    {dx, dz} = {x - px, z - pz}
    {dx * cos - dz * sin, y - py, dx * sin + dz * cos}
  end

  defp from_platform({px, py, pz}, yaw, {rx, ry, rz}) do
    {sin, cos} = {:math.sin(yaw), :math.cos(yaw)}
    {px + rx * cos + rz * sin, py + ry, pz - rx * sin + rz * cos}
  end

  @doc """
  A rider's position relative to a Platform unit that stands still (a creature spawned as one, Hycrest's Chua Warblimp)
  as the zone's: `{:ok, position}`, or `:error` when `unit_id` is no such unit. The client sends the position of a player
  on any Platform unit relative to it, moving or not.
  """
  @spec still_to_world(map(), non_neg_integer(), vec()) :: {:ok, vec()} | :error
  def still_to_world(state, unit_id, relative) do
    case state.zone_creatures.creatures[unit_id] do
      %{spawn_def: %{entity_type: @platform}, entity: %{position: place, rotation: {yaw, _, _}}} -> {:ok, from_platform(place, yaw, relative)}
      _ -> :error
    end
  end

  @doc "The platform of unit `unit_id`, or nil."
  @spec get(map(), non_neg_integer()) :: t() | nil
  def get(state, unit_id), do: Map.get(Map.get(state, :platforms) || %{}, unit_id)

  ## A platform a script sends off

  @doc "Send the unit `guid` off along the client's spline `spline_id`, once, at the time of its nodes: `{:ok, state}`, or `:error`."
  @spec start(map(), non_neg_integer(), non_neg_integer(), integer()) :: {:ok, map()} | :error
  def start(state, guid, spline_id, now) do
    with {:ok, spline} <- track(spline_id, 0, -1.0),
         {:ok, row} <- Store.get_spline(spline_id) do
      yaws = row.nodes |> Enum.slice(1..-2//1) |> Enum.map(&(2 * :math.atan2(&1.facing1, &1.facing3))) |> unwound()
      platform = %{spline: spline, started: now, yaw: hd(yaws), yaws: yaws, aboard: [], halted: nil}

      {:ok,
       state
       |> put_platform(guid, platform)
       |> update_creature(guid, &(&1 |> Map.put(:platform, platform) |> place(position(platform, now), heading(platform, now))))}
    end
  end

  # Each yaw within half a turn of the one before, so that the way between two is the short one.
  defp unwound([first | rest]) do
    {yaws, _} =
      Enum.map_reduce(rest, first, fn yaw, last ->
        yaw = yaw - 2 * :math.pi() * Float.round((yaw - last) / (2 * :math.pi()))
        {yaw, yaw}
      end)

    [first | yaws]
  end

  @doc """
  Put the unit `guid` aboard the platform `platform_guid` (one sent off by `start/4`), at `at` relative to it and turned by
  `yaw` on it. Unchanged when that is no such platform.
  """
  @spec board(map(), non_neg_integer(), non_neg_integer(), vec(), float()) :: map()
  def board(state, guid, platform_guid, at, yaw) do
    case get(state, platform_guid) do
      %{aboard: aboard} = platform ->
        state
        |> put_platform(platform_guid, %{platform | aboard: [guid | aboard]})
        |> update_creature(guid, &Map.put(&1, :aboard, %{platform: platform_guid, at: at, yaw: yaw, seen_from: &1.entity.position}))

      _ ->
        state
    end
  end

  @doc "Stop a platform sent off by `start/4` where it is: `{commands, state}`, the commands for those who see it."
  @spec halt(map(), non_neg_integer(), integer()) :: {[map()], map()}
  def halt(state, guid, now) do
    case get(state, guid) do
      %{yaws: _, halted: nil} = platform ->
        platform = %{platform | halted: elapsed(platform, now)}
        {position, yaw} = {position(platform, now), heading(platform, now)}
        state = state |> put_platform(guid, platform) |> update_creature(guid, &(&1 |> Map.put(:platform, platform) |> place(position, yaw)))
        {BezgelorProtocol.CreatureMovement.held_commands(position, {yaw, 0.0, 0.0}), state}

      _ ->
        {[], state}
    end
  end

  @doc """
  From where a unit counts as seen: itself, or for one aboard a platform that platform, so that the two come into a player's
  view and leave it together (the client can only put a unit on a platform it knows).
  """
  @spec seen_from(map(), vec()) :: vec()
  def seen_from(%{aboard: %{seen_from: position}}, _own), do: position
  def seen_from(_creature, own), do: own

  @doc "The player `player` now stands on the unit `unit_id` (0: on none), by its client."
  @spec platform_changed(map(), non_neg_integer(), non_neg_integer(), integer()) :: map()
  def platform_changed(state, player, unit_id, now) do
    case {get(state, unit_id), state.entities[player]} do
      {%{yaws: _} = platform, %{position: {_, _, _} = position}} ->
        Map.put(state, :rail_riders, Map.put(riders(state), player, {unit_id, to_relative(platform, now, position)}))

      _ ->
        if Map.has_key?(riders(state), player), do: Map.put(state, :rail_riders, Map.delete(riders(state), player)), else: state
    end
  end

  @doc "The player moved to `position`: a rider of a platform sent off is carried on from there."
  @spec rider_moved(map(), non_neg_integer(), vec(), integer()) :: map()
  def rider_moved(%{rail_riders: riders} = state, player, position, now) when is_map_key(riders, player) do
    {unit_id, _} = riders[player]

    case get(state, unit_id) do
      nil -> Map.put(state, :rail_riders, Map.delete(riders, player))
      platform -> Map.put(state, :rail_riders, Map.put(riders, player, {unit_id, to_relative(platform, now, position)}))
    end
  end

  def rider_moved(state, _player, _position, _now), do: state

  @doc """
  The player's own movement in a step from `from` to `to`, `before` and `state` being the zone before and after it: for a rider of a
  platform sent off, the places aboard, since the ride itself moves nobody's feet (client test: the explosives' 2 s cast on the train
  was interrupted as movement); for everybody else the step as it is.
  """
  @spec own_step(map(), map(), non_neg_integer(), vec(), vec()) :: {vec(), vec()}
  def own_step(before, state, player, from, to) do
    case {riders(before), riders(state)} do
      {%{^player => {unit_id, was}}, %{^player => {unit_id, is}}} -> {was, is}
      _ -> {from, to}
    end
  end

  defp riders(state), do: Map.get(state, :rail_riders) || %{}

  defp put_platform(state, guid, platform), do: Map.put(state, :platforms, Map.put(Map.get(state, :platforms) || %{}, guid, platform))
  defp update_creature(state, guid, fun), do: %{state | zone_creatures: Creatures.update(state.zone_creatures, guid, fun)}

  @doc "One creature tick: the zone's record of each platform goes to where it now is (nobody about: left)."
  @spec tick(map(), integer()) :: map()
  def tick(%{platforms: platforms} = state, now) when map_size(platforms) > 0 do
    if MapSet.size(state.players) == 0 do
      state
    else
      Enum.reduce(platforms, state, fn
        {guid, %{yaws: _} = platform}, state ->
          run(state, guid, platform, now)

        {guid, platform}, state ->
          update_creature(state, guid, &place(&1, position(platform, now)))
      end)
      |> carry_riders(now)
    end
  end

  def tick(state, _now), do: state

  # One a script sent off: it and what is aboard it. Its script takes it away again, and with it goes its record.
  defp run(state, guid, platform, now) do
    if Map.has_key?(state.zone_creatures.creatures, guid) do
      {position, yaw} = {position(platform, now), heading(platform, now)}
      state = update_creature(state, guid, &place(&1, position, yaw))

      Enum.reduce(platform.aboard, state, fn passenger, state ->
        update_creature(state, passenger, fn %{aboard: aboard} = c ->
          at = from_platform(position, yaw, aboard.at)
          # (its home goes along: a guard is never far from it, and back there when its fight ends)
          c = %{place(c, at, yaw + aboard.yaw) | spawn_position: at, aboard: %{aboard | seen_from: position}}
          if Map.get(c, :leash_position), do: %{c | leash_position: at}, else: c
        end)
      end)
    else
      %{state | platforms: Map.delete(state.platforms, guid)}
    end
  end

  # A rider who stands still sends nothing, so the zone moves its record of them.
  defp carry_riders(%{rail_riders: riders} = state, now) when map_size(riders) > 0 do
    Enum.reduce(riders, state, fn {player, {unit_id, relative}}, state ->
      with %{halted: nil} = platform <- get(state, unit_id),
           %{position: {_, _, _}} = entity <- state.entities[player] do
        at = to_world(platform, now, relative)

        %{
          state
          | entities: Map.put(state.entities, player, %{entity | position: at}),
            spatial_grid: SpatialGrid.update(state.spatial_grid, player, at)
        }
      else
        _ -> state
      end
    end)
  end

  defp carry_riders(state, _now), do: state

  defp place(creature, position, yaw),
    do: %{creature | entity: %{creature.entity | position: position, rotation: {yaw, 0.0, 0.0}}}

  defp place(creature, position),
    do: %{creature | entity: %{creature.entity | position: position}}

  defp yaw(%{entity: %{rotation: {yaw, _, _}}}), do: yaw / 1
  defp yaw(_), do: 0.0
end
