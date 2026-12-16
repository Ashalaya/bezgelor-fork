defmodule BezgelorWorld.Scripts.OpeningDoors.Contest do
  @moduledoc false

  alias BezgelorCore.EntityClock
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Script.Context

  # Build 16042. The casting hands (attachments 11 and 10) average 3.90 m
  # and 6.09 m above the actors. Both beams and the bubble use the invisible
  # target's CHEST (8), 1.46 m above its origin.
  @target_lift (3.90 + 6.09) / 2 - 1.46

  # The client drops the beams when the camera-free batch expires. Renew
  # before expiry if the player is still working through the waves.
  @beam_ms 120_000
  @renew_ms @beam_ms - 1_000

  def tick(ctx, guid, guide, avatar, nil) do
    {x, y, z} = Context.creature(ctx, guide).position
    {ax, ay, az} = Context.creature(ctx, avatar).position
    middle = {(x + ax) / 2, (y + ay) / 2 + @target_lift, (z + az) / 2}
    tag = {:beam_target, guid}
    flags = %{passive: true, stationary: true, invulnerable: true, untargetable: true}

    {[
       {:spawn, 48_983, middle, tag: tag, only_for: guid, faction: 219, keep_height: true},
       {:set_flags, {:spawned, tag}, flags},
       {:auto_attack, {:spawned, tag}, false}
     ], :pending}
  end

  def tick(%{now: now}, _guid, _guide, _avatar, %{renew_at: at} = token) when now < at,
    do: {[], token}

  # The spawn action assigns the target's unit id after the first check.
  def tick(ctx, guid, guide, avatar, token) do
    case Context.spawned(ctx, {:beam_target, guid}) do
      [target] -> play(guid, guide, avatar, target, Context.now(ctx), token)
      [] -> {[], token}
    end
  end

  defp play(guid, guide, avatar, target, now, previous) do
    # Emotes 47 and 280 hold the same sequences (867 and 887) as effects
    # 23532 and 22594 in visual groups 9963 and 9964, until explicitly reset.
    casts = [
      {guide, avatar, 47, 6_697, 24_180},
      {avatar, guide, 280, 6_698, 24_179}
    ]

    poses =
      for {actor, opponent, emote, _, _} <- casts,
          previous == :pending,
          packet <- [
            turn(actor, %{type: :set_rotation_face_unit, unit_id: opponent, blend: true}),
            %World.ServerEntityStandState{unit_id: actor, stand_state: 7, emote_id: emote}
          ],
          do: packet

    beams =
      for {actor, _, _, missile, _} <- casts do
        %World.ServerCinematicMissileActorAdd{
          missile_actor_unit_id: Cinematic.next_id(),
          from_unit_id: actor,
          to_unit_id: target,
          spell4_client_missile_id: missile
        }
      end

    effects =
      for {actor, _, _, _, visual} <- casts do
        %World.ServerCinematicVisualEffectAdd{
          visual_effect_unique_id: Cinematic.next_id(),
          visual_effect_id: visual,
          unit_id: actor
        }
      end

    token = %{
      actors: [guide, avatar],
      beam_ids: Enum.map(beams, & &1.missile_actor_unit_id),
      effect_ids: Enum.map(effects, & &1.visual_effect_unique_id),
      renew_at: now + @renew_ms
    }

    {packets(guid, poses, end_frames(previous) ++ effects ++ beams, @beam_ms), token}
  end

  def stop(_guid, nil), do: []
  def stop(guid, :pending), do: remove_target(guid)

  def stop(guid, %{actors: actors} = token) do
    poses =
      for actor <- actors,
          packet <- [
            turn(actor, %{type: :set_rotation_defaults, blend: true}),
            %World.ServerEntityStandState{unit_id: actor, stand_state: 3}
          ],
          do: packet

    packets(guid, poses, end_frames(token), 100) ++ remove_target(guid)
  end

  defp end_frames(:pending), do: []

  defp end_frames(%{beam_ids: beam_ids, effect_ids: effect_ids}) do
    beams =
      for id <- beam_ids do
        %World.ServerCinematicMissileActorRemove{missile_actor_unit_id: id}
      end

    effects =
      for id <- effect_ids do
        %World.ServerCinematicVisualEffectEnd{visual_effect_unique_id: id}
      end

    beams ++ effects
  end

  defp remove_target(guid), do: [{:despawn, {:spawned, {:beam_target, guid}}}]

  defp turn(actor, command) do
    %World.ServerEntityCommand{guid: actor, time: EntityClock.now(), commands: [command]}
  end

  # As in ScriptHooks' :visual_effect, the client needs a frame batch. Keep
  # both facing and effects private and leave the player's camera and UI alone.
  defp packets(guid, poses, frames, duration) do
    notify = %World.ServerCinematicNotify{delay: duration}

    for packet <- poses ++ [notify] ++ frames ++ [notify, %World.ServerCinematicComplete{}],
        do: {:packet, guid, packet}
  end
end
