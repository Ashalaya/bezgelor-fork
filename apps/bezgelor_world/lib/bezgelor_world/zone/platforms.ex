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

  ## A path of a home's plug

  The cars of the Ferris Wheel (`Housing.Plugs.prop_units/2`, GitHub #1020) come and go with their plug
  (`refresh/2`), and the client's spline for them (12934) lies where the plug's cell was built, in the plug's own
  world. Their spawn says `platform_path: %{spline_id, period_ms, phase}`: a loop that starts where the unit
  stands, once round in `period_ms`, the unit `phase` (0 to 1) of the way round when the zone's clock is a
  multiple of the period. Viewers are sent its places for the next minute with their times
  (`CreatureMovement.key_commands/5`), and again every half minute.

  Kept in the zone's state under `:platforms` (`%{guid => platform}`); the creature's state carries the same
  record under `:platform`.
  """

  alias BezgelorCore.Spline
  alias BezgelorData.Store
  alias BezgelorProtocol.CreatureMovement
  alias BezgelorWorld.Zone.{Creatures, Lifts}

  @platform 11
  # "Exanite Door - M3182 - Grimvault" (53573): a Platform unit that is a door.
  @doors [53_573]
  @one_way [0, 3]
  @back_and_forth 6
  @cyclic 2

  # What a viewer of a plug's loop is sent: a place a second for a minute, renewed every half minute.
  @keys %{for_ms: 60_000, step_ms: 1_000}
  @renew_ms 30_000

  @type vec :: {float(), float(), float()}
  @type t :: %{
          required(:spline) => Spline.t(),
          required(:started) => integer(),
          required(:yaw) => float(),
          optional(:keys) => %{for_ms: pos_integer(), step_ms: pos_integer()},
          optional(:renew_at) => integer()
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

  @doc """
  The zone's platforms once units have come or gone (a home's plugs): a new unit with a `platform_path` starts on
  its loop, and one that is gone is no platform any more.
  """
  @spec refresh(map(), integer(), (non_neg_integer(), [map()] -> any())) :: map()
  def refresh(state, now, broadcast \\ &broadcast/2) do
    known = Map.get(state, :platforms) || %{}

    kept =
      Map.filter(known, fn {guid, _} -> Map.has_key?(state.zone_creatures.creatures, guid) end)

    new =
      for creature <- Creatures.list(state.zone_creatures),
          config = get_in(creature, [:spawn_def, :platform_path]),
          not Map.has_key?(kept, creature.entity.guid),
          {:ok, platform} <- [on_loop(config, creature, now)],
          into: %{},
          do: {creature.entity.guid, platform}

    creatures =
      Enum.reduce(new, state.zone_creatures, fn {guid, platform}, creatures ->
        Creatures.update(
          creatures,
          guid,
          &place(Map.put(&1, :platform, platform), position(platform, now))
        )
      end)

    state = %{state | zone_creatures: creatures} |> Map.put(:platforms, Map.merge(kept, new))
    for {guid, platform} <- new, do: broadcast.(guid, key_commands(platform, now))
    state
  end

  @doc false
  def on_loop(%{spline_id: spline_id, period_ms: period_ms, phase: phase}, creature, now) do
    with {:ok, row} <- Store.get_spline(spline_id),
         [_, first | _] = nodes <- row.nodes,
         {x, y, z} = creature.spawn_position,
         length_s when length_s > 0 <- nodes |> Enum.map(&(&1.frame_time || 0.0)) |> Enum.max(),
         nodes =
           Enum.map(nodes, fn n ->
             %{
               position:
                 {n.position0 - first.position0 + x, n.position1 - first.position1 + y,
                  n.position2 - first.position2 + z},
               delay: n.delay || 0.0,
               frame_time: (n.frame_time || 0.0) * period_ms / 1000 / length_s
             }
           end),
         {:ok, spline} <- Spline.new(spline_id, nodes, row.spline_type || 1, @cyclic, -1.0) do
      {:ok,
       %{
         spline: spline,
         started: now - Integer.mod(now, period_ms) - round(phase * period_ms),
         yaw: yaw(creature),
         keys: @keys,
         renew_at: now + @renew_ms
       }}
    else
      _ -> :error
    end
  end

  defp key_commands(%{keys: %{for_ms: for_ms, step_ms: step_ms}} = platform, now),
    do: CreatureMovement.key_commands(platform.spline, now - platform.started, for_ms, step_ms)

  defp broadcast(guid, commands) do
    case BezgelorWorld.CreatureViewers.viewers(guid) do
      [] ->
        :ok

      viewers ->
        data = CreatureMovement.encode(guid, commands)

        Enum.each(
          viewers,
          &BezgelorProtocol.Connection.send_packet(&1, :server_entity_command, data)
        )
    end
  end

  @doc "The spline a captured platform moves on: its captured mode, a one-way one run back and forth."
  @spec build(map()) :: {:ok, Spline.t()} | :error
  def build(%{spline_id: spline_id, mode: mode, speed: speed}) do
    mode = if mode in @one_way, do: @back_and_forth, else: mode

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
  def position(%{spline: spline, started: started}, now),
    do: Spline.position_at(spline, max(0, now - started))

  @doc "A rider's position relative to the platform as the zone's (as `Zone.Lifts.to_world/3`)."
  @spec to_world(t(), integer(), vec()) :: vec()
  def to_world(%{yaw: yaw} = platform, now, {rx, ry, rz}) do
    {px, py, pz} = position(platform, now)
    {sin, cos} = {:math.sin(yaw), :math.cos(yaw)}
    {px + rx * cos + rz * sin, py + ry, pz - rx * sin + rz * cos}
  end

  @doc "The platform of unit `unit_id`, or nil."
  @spec get(map(), non_neg_integer()) :: t() | nil
  def get(state, unit_id), do: Map.get(Map.get(state, :platforms) || %{}, unit_id)

  @doc "One creature tick: the zone's record of each platform goes to where it now is (nobody about: left)."
  @spec tick(map(), integer()) :: map()
  def tick(%{platforms: platforms} = state, now) when map_size(platforms) > 0 do
    if MapSet.size(state.players) == 0 do
      state
    else
      zone_creatures =
        Enum.reduce(platforms, state.zone_creatures, fn {guid, platform}, creatures ->
          Creatures.update(creatures, guid, &place(&1, position(platform, now)))
        end)

      renew(%{state | zone_creatures: zone_creatures}, now)
    end
  end

  def tick(state, _now), do: state

  # The loops whose viewers are due the next places.
  defp renew(state, now) do
    due =
      for {guid, %{renew_at: at} = platform} <- state.platforms, now >= at, do: {guid, platform}

    renewed =
      for {guid, platform} <- due, into: %{} do
        broadcast(guid, key_commands(platform, now))
        {guid, %{platform | renew_at: now + @renew_ms}}
      end

    %{state | platforms: Map.merge(state.platforms, renewed)}
  end

  defp place(creature, position),
    do: %{creature | entity: %{creature.entity | position: position}}

  defp yaw(%{entity: %{rotation: {yaw, _, _}}}), do: yaw / 1
  defp yaw(_), do: 0.0
end
