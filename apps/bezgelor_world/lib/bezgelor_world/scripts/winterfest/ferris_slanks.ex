defmodule BezgelorWorld.Scripts.Winterfest.FerrisSlanks do
  @moduledoc """
  The slanks of the Ferris Wheel Heights (SuperMall, public event 679, world 3094): they wander, and a
  destroyed nest lets its Nest Slanks out.

  Retail (the recordings of the Ferris Wheel Heights, `winterfest-stations-recordings.md`): the Festive
  Slanks "run about the streets and hedges outside, never attack"; a nest is destroyed by pressing it
  ("Destroying Nest", about 2 s, a burst of confetti) and "then Nest Slanks run out and can be caught".

  * **The station opens** (the gather step 4567 becomes active): each Festive Slank (68121) and the unique
    Mall Slank (68123) starts walking a small circuit round the place it stands, every one its own
    (`Actions` `{:patrol, ...}`, the AI's own patrol, no engine change). A nest a previous run destroyed is
    put back where the instance placed it, and the Nest Slanks left over from the last run are removed, so a
    second run starts as the first did.
  * **A nest is destroyed** (`on_activate`, the press of a nest, creature 68124, 68140 or 68141, whose own
    activate spell 83573 despawns it): `@per_nest` Nest Slanks (72562) appear at the nest and run out along
    a circuit of their own, which they keep walking. No Nest Slank stands in the instance before that. The
    client's rows name no count (the spell's effects are a use, SetBusy, DespawnUnit and a RavelSignal), so
    the count is ours (docs/design/designed-values.md).
  * **The station ends** (the capture step succeeds, or the run finishes): every slank stands where it is
    again, and the Nest Slanks are removed.

  A slank is never needed to be anywhere: a slank counts again on every throw, so the 24 Festive Slanks
  placed from the start alone carry the capture step's 20, and a nest whose slanks wander off or are never
  caught costs nothing.
  """
  use BezgelorWorld.Script, map: 3094

  alias BezgelorData.Instances
  alias BezgelorWorld.Script.Context

  @event 679
  @mall 3094
  @gather 4567
  @captures 4566

  @festive 68_121
  @mall_slank 68_123
  @nest_slank 72_562
  @nests [68_124, 68_140, 68_141]

  # Nest Slanks a nest lets out (our choice).
  @per_nest 2
  # The walking pace of a wandering slank and of one that has just run out of its nest (m/s; ours).
  @wander_speed 3.0
  @run_speed 5.0
  # How far a circuit's points lie from the slank's home, in metres (ours).
  @wander_radius 9.0
  @pause_ms 1_500

  @impl true
  def on_load(_ctx), do: {[], %{released: MapSet.new()}}

  @impl true
  def on_public_event_objective(@event, @gather, :active, _count, ctx),
    do: restock(ctx) ++ wander(ctx)

  # A step advanced by a game master past the gather opens the captures without it: the slanks wander then.
  def on_public_event_objective(@event, @captures, :active, _count, ctx), do: wander(ctx)

  def on_public_event_objective(@event, @captures, status, _count, ctx)
      when status in [:succeeded, :failed],
      do: stand_down(ctx)

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, _result, ctx), do: stand_down(ctx)
  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # A nest was pressed: its slanks come out of it (once for each nest).
  @impl true
  def on_activate(_player, %{creature_id: id, guid: guid, position: at}, kind, ctx)
      when id in @nests and kind in [:activate, :plain] do
    s = Context.state(ctx)

    if MapSet.member?(s.released, guid) do
      :ok
    else
      {release(guid, at), %{s | released: MapSet.put(s.released, guid)}}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @doc "The Creature2 id of the Nest Slank a destroyed nest lets out."
  def released, do: @nest_slank

  @doc "How many Nest Slanks a destroyed nest lets out."
  def per_nest, do: @per_nest

  @doc "The Creature2 ids of the nests that let slanks out."
  def nests, do: @nests

  # -- the nests ------------------------------------------------------------------------

  defp release(nest_guid, at) do
    {x, y, z} = at

    for i <- 1..@per_nest//1 do
      tag = {:nest_slank, nest_guid, i}

      [
        {:spawn, @nest_slank, {x, y, z}, tag: tag, keep_height: true, yaw: yaw({nest_guid, i})},
        {:patrol, {:spawned, tag}, circuit(at, {nest_guid, i}, 1.4 * @wander_radius),
         speed: @run_speed, pause_ms: @pause_ms}
      ]
    end
    |> List.flatten()
  end

  # The nests the instance places and a destroyed one took out of the world come back, and the Nest Slanks
  # of the run before are gone.
  defp restock(ctx) do
    standing =
      for id <- @nests, c <- Context.creatures(ctx, id), do: {id, c.spawn_position || c.position}

    missing =
      for spawn <- Instances.spawns(Instances.for_world(@mall), :normal),
          spawn.creature_id in @nests,
          not Enum.any?(standing, fn {id, at} ->
            id == spawn.creature_id and Context.distance(at, spawn.position) < 0.5
          end),
          do:
            {:spawn, spawn.creature_id, spawn.position,
             yaw: spawn.yaw,
             level: spawn.level,
             faction: spawn.faction1,
             entity_type: spawn.entity_type,
             display_info: spawn.display_info,
             outfit_info: spawn.outfit_info}

    [{:despawn, {:creature_id, @nest_slank}} | missing]
  end

  # -- the wandering --------------------------------------------------------------------

  defp wander(ctx) do
    for id <- [@festive, @mall_slank],
        c <- Context.creatures(ctx, id),
        home = c.spawn_position || c.position,
        do:
          {:patrol, c.guid, circuit(home, c.guid, @wander_radius),
           speed: @wander_speed, pause_ms: @pause_ms}
  end

  # The station is over: no slank walks on, and the Nest Slanks go.
  defp stand_down(ctx) do
    stops =
      for id <- [@festive, @mall_slank],
          c <- Context.creatures(ctx, id),
          # (a one-point patrol is no patrol: the slank stands where it halted)
          do: {:patrol, c.guid, [c.position], speed: @wander_speed}

    [{:despawn, {:creature_id, @nest_slank}} | stops]
  end

  # Four points round `home`, at a spread of angles and distances that is the same for the same `seed`
  # and differs between slanks, so no two walk the same circuit.
  defp circuit({x, y, z}, seed, radius) do
    start = :erlang.phash2({seed, :start}, 628) / 100

    for k <- 0..3 do
      angle = start + k * 1.57 + :erlang.phash2({seed, k, :angle}, 60) / 100
      distance = radius * (0.5 + :erlang.phash2({seed, k, :distance}, 50) / 100)
      {x + distance * :math.cos(angle), y, z + distance * :math.sin(angle)}
    end
  end

  defp yaw(seed), do: :erlang.phash2({seed, :yaw}, 628) / 100 - 3.14
end
