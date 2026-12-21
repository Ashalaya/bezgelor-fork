defmodule BezgelorWorld.Cinematic.ProtostarHolidayIntro do
  @moduledoc """
  "ProtostarHolidayIntro": Phineas Rotostar welcomes the shoppers to the Protostar Winterfest
  SuperMall (world 3094), played on every arrival there (`BezgelorWorld.Scripts.ProtostarWinterfestMapScript`).

  No capture holds it: it is a port of the contributor data of PR #408 (Quantica), which reads the
  client's cinematic. From that data:

    * nine actors at the mall's stage (camera, Phineas, overlays, a Chua, a shopper, props, a bot,
      FX, lights), each played with VisualEffect 45237;
    * eight camera shots attached to the camera actor;
    * ten subtitles (741162-741171);
    * the player hidden from the start to 10.6 s and again from 30.4 s, moved twice, with the mall's
      sound and voice effects on them (48767 / 48570 alternating, 21853, 48773);
    * 39.1 s, cancellable.

  The stage is the mall's central floor by Papa Phineas' hologram (the actors stand in a ring of a
  few metres, none of it captured).
  """
  use BezgelorWorld.Cinematic

  alias BezgelorProtocol.Packets.World

  @stage {464.316, -908.09, 278.191}
  @actors [70_627, 70_628, 70_629, 72_402, 72_404, 72_406, 72_467, 72_405, 72_403]
  @camera 70_627
  @actor_visual 45_237

  @texts [
    {741_162, 2300, 5600},
    {741_163, 5700, 11_400},
    {741_164, 12_400, 16_900},
    {741_165, 17_000, 20_100},
    {741_166, 20_200, 21_200},
    {741_167, 21_300, 22_033},
    {741_168, 22_067, 25_933},
    {741_169, 25_967, 30_500},
    {741_170, 30_600, 33_900},
    {741_171, 34_000, 38_600}
  ]

  # {delay, attach id, transition type, start, mid, end}
  @shots [
    {0, 7, 0, 1500, 0, 1500},
    {10_567, 8, 3, 500, 200, 500},
    {17_133, 9, 0, 1500, 0, 1500},
    {20_200, 10, 0, 1500, 0, 1500},
    {21_300, 11, 0, 1500, 0, 1500},
    {22_067, 12, 0, 1500, 0, 1500},
    {25_967, 13, 0, 1500, 0, 1500},
    {30_400, 14, 0, 1500, 0, 1500}
  ]

  @flags [
    {0, 130_815},
    {17_133, 262_143},
    {21_300, 130_815},
    {25_967, 262_143},
    {30_400, 261_887}
  ]

  # Where the player is put during the welcome, and the sounds played on them.
  @first_place {503.976, -908.09, 405.014}
  @second_place {203.344, -863.589, 258.242}
  @sound_a 48_767
  @sound_b 48_570
  @mute_game_audio 21_853
  @voice 48_773
  @hidden_from 10_567
  @hidden_to 30_400

  @impl true
  def build(viewer) do
    c =
      new(duration: 39_133, flags: 0x7, cancel: 2)
      |> start_transition(transition(0, 0x1, 2, 1000, 0, 1000))
      |> end_transition(transition(38_133, 0x0, 0))

    c =
      Enum.reduce(@actors, c, fn creature_id, c ->
        add_actor(c, actor(creature_id, 0x6, :math.pi(), @stage), [visual_effect(@actor_visual)])
      end)

    camera = get_actor(c, @camera)

    c =
      Enum.reduce(@texts, c, fn {text, from, to}, c -> add_text(c, text, from, to) end)
      |> add_camera(
        Enum.reduce(@shots, [], fn {delay, attach, type, s, m, e}, cam ->
          cam |> camera_attach(camera, delay, attach) |> camera_transition(delay, type, s, m, e)
        end)
      )
      |> scale_transition(2, 1500, 0, 1500)

    add_keyframes(c, player_frames(viewer.guid))
  end

  @doc "How long the welcome runs (ms)."
  def duration_ms, do: 39_133

  # The player: hidden and shown, moved, and the mall's effects on them.
  defp player_frames(guid) do
    [a, b, c2, d, e] = for _ <- 1..5, do: next_id()

    [
      %World.ServerCinematicActorVisibility{delay: @hidden_from, unit_id: 0, hide: false},
      %World.ServerCinematicActorVisibility{delay: @hidden_to, unit_id: 0, hide: true},
      %World.ServerCinematic022B{},
      %World.ServerCinematicTransitionPosition{delay: 0, position: @first_place},
      %World.ServerCinematicTransitionPosition{delay: 22_067, position: @second_place}
    ] ++
      for({delay, flags} <- @flags, do: flags_keyframe(delay, flags)) ++
      [
        effect(a, @sound_a, guid, 0),
        %World.ServerCinematicVisualEffectEnd{delay: 10_567, visual_effect_unique_id: a},
        effect(b, @sound_b, guid, 10_567),
        %World.ServerCinematicVisualEffectEnd{delay: 21_300, visual_effect_unique_id: b},
        effect(c2, @sound_a, guid, 21_300),
        %World.ServerCinematicVisualEffectEnd{delay: 25_967, visual_effect_unique_id: c2},
        effect(d, @sound_b, guid, 25_967),
        %World.ServerCinematicVisualEffectEnd{delay: 30_367, visual_effect_unique_id: d},
        effect(e, @sound_a, guid, 30_367),
        visual_effect(@mute_game_audio, guid),
        visual_effect(@voice, guid)
      ]
  end

  defp effect(id, visual_effect_id, guid, delay),
    do: %World.ServerCinematicVisualEffectAdd{
      delay: delay,
      unit_id: guid,
      visual_effect_unique_id: id,
      visual_effect_id: visual_effect_id,
      position: {0.0, 0.0, 0.0},
      remove_on_camera_end: false
    }
end
