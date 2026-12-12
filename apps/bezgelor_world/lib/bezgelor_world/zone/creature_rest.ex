defmodule BezgelorWorld.Zone.CreatureRest do
  @moduledoc """
  Creatures that rest between walks (`BezgelorData.RestCycles`, `BezgelorCore.RestCycle`): a
  Shoveljaw Crusher lies dug into the ground with only its back showing, now and then comes
  up, walks a few metres around its spawn and digs in again; a Whimthorn stays hidden as a
  plant until it is disturbed.

  The rest pose is an emote's StandState: `/sleep` (Emotes 32) is StandState 2 with
  Default_Sleep (ModelSequence 625) as its loop. The client plays the way into and out of it
  from ModelSequenceTransition: Default_Stand (150) to Default_Sleep is Default_StandtoSleep
  (626), back is Default_SleeptoStand (627). On the Shoveljaw's model (Boulderback.m3) those
  are the clips of Special_Burrow_Down and Special_Burrow_Up, and Default_Sleep is
  Special_Burrowed_Loop: the sleep is the burrow. Getting up is StandState Stand (0), whose
  idle is Default_Stand, so the transition back plays; State0 (3) has AP_State0_Idle, which
  these models lack.

  The creature is created lying (StandState stat 2, `:stand_state`), a viewer who comes later
  sees it as it is, and a fight (`CreatureCombat.combat_stance/2`: Stand) brings it up.
  After a fight or a respawn it stands `settle_ms`, then lies down where it is.
  """

  alias BezgelorCore.{AI, Movement, RestCycle}
  alias BezgelorData.RestCycles
  alias BezgelorProtocol.Packets.World.ServerEntityStandState
  alias BezgelorWorld.CreatureViewers

  @doc """
  A creature just built from its spawn: one that rests is created lying, its first rest not
  drawn yet. World objects and patrolling spawns do not rest.
  """
  @spec spawned(map()) :: map()
  def spawned(%{entity: %{creature_id: creature_id}} = c) do
    with %{stand_state: stand} <- RestCycles.get(creature_id),
         true <- (get_in(c, [:spawn_def, :entity_type]) || 0) == 0,
         # A spawn the captures give a patrol walks it (one of Algoroc's two captured Crushers).
         false <- match?(%AI{patrol_enabled: true}, Map.get(c, :ai)) do
      c |> Map.put(:rest, RestCycle.spawned()) |> Map.put(:stand_state, stand)
    else
      _ -> c
    end
  end

  def spawned(c), do: c

  @doc "Whether a creature has a rest cycle."
  @spec rests?(map()) :: boolean()
  def rests?(c), do: Map.has_key?(c, :rest)

  @doc "A fight or a respawn: it stands (what the client now shows), and lies down later."
  @spec disturbed(map()) :: map()
  def disturbed(%{rest: nil} = c), do: c
  def disturbed(%{rest: _} = c), do: c |> Map.put(:rest, nil) |> Map.delete(:stand_state)
  def disturbed(c), do: c

  @doc """
  One idle tick of a resting creature: `{action, creature}`, the action being `:none`, `:rise`,
  `:lie_down` (told to its viewers here) or `{:walk, path}` (the AI walks it; the zone sends
  the path and moves the entity to its end). `:skip` for a creature that does not rest now:
  none, a patrolling one, or one that `may?` not (scripted, busy, under crowd control).
  """
  @spec step(map(), integer(), boolean(), (() -> float())) :: {term(), map()} | :skip
  def step(c, now, may?, rand \\ &:rand.uniform/0)

  def step(%{rest: rest, ai: %AI{state: state} = ai, entity: entity} = c, now, true, rand)
      when state in [:idle, :wandering] do
    case RestCycles.get(entity.creature_id) do
      nil ->
        :skip

      entry ->
        {action, rest} = RestCycle.step(rest, entry, now, state == :wandering, rand)
        c = %{c | rest: rest}

        case action do
          :none ->
            {:none, c}

          :rise ->
            stand_state(entity.guid, ServerEntityStandState.stand(), 0)
            {:rise, Map.delete(c, :stand_state)}

          :lie_down ->
            # From Stand, so the client finds the way down (Default_Stand -> Default_Sleep is StandtoSleep):
            # after a fight the creature is in State0, whose idle (AP_State0_Idle) these models lack.
            stand_state(entity.guid, ServerEntityStandState.stand(), 0)
            stand_state(entity.guid, entry.stand_state, entry.emote_id)
            {:lie_down, Map.put(c, :stand_state, entry.stand_state)}

          {:walk, metres} ->
            walk(c, metres, ai, now, rand)
        end
    end
  end

  def step(_c, _now, _may?, _rand), do: :skip

  # A walk to a point `metres` from the spawn in a random direction, along the ground at the height the
  # creature stands above it at its spawn (a Shoveljaw's spawn is half in the ground, as in retail).
  defp walk(%{entity: entity} = c, metres, ai, now, rand) do
    {sx, sy, sz} = c.spawn_position
    angle = rand.() * 2 * :math.pi()
    {dx, dz} = {sx + metres * :math.sin(angle), sz + metres * :math.cos(angle)}
    ground = ground_fn(Map.get(c, :world_id), c.spawn_position)
    destination = {dx, if(ground, do: ground.(dx, dz), else: sy), dz}
    path = Movement.direct_path(entity.position, destination, ground)

    if length(path) > 1 do
      duration = Movement.path_duration(path, ai.wander_speed)
      {{:walk, path}, %{c | ai: AI.start_wander(ai, path, duration, now)}}
    else
      {:none, c}
    end
  end

  # The terrain under {x, z} plus the spawn's height above the terrain, or nil without terrain there.
  defp ground_fn(world_id, {sx, sy, sz}) when is_integer(world_id) do
    case BezgelorData.Terrain.height_at(world_id, sx, sz) do
      base when is_number(base) ->
        offset = sy - base

        fn x, z ->
          case BezgelorData.Terrain.height_at(world_id, x, z) do
            h when is_number(h) -> h + offset
            _ -> sy
          end
        end

      _ ->
        nil
    end
  end

  defp ground_fn(_world_id, _spawn), do: nil

  defp stand_state(guid, stand_state, emote_id) do
    packet = %ServerEntityStandState{unit_id: guid, stand_state: stand_state, emote_id: emote_id}
    {:ok, writer} = ServerEntityStandState.write(packet, BezgelorProtocol.PacketWriter.new())
    data = BezgelorProtocol.PacketWriter.to_binary(writer)

    for pid <- CreatureViewers.viewers(guid),
        do: BezgelorProtocol.Connection.send_packet(pid, :server_entity_stand_state, data)

    :ok
  end
end
