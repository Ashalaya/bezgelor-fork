defmodule BezgelorWorld.Cinematic.TresayneIntro do
  @moduledoc """
  "GC083 - Tresayne Intro" (Cinematic 83, the Everpool Sanctum in Wilderrun): Tresayne Toria receives the player who
  passed her trials, and a sister comes in from the north with the Strain in her. Played to the player who hands in
  "Blademother's Refuge" (quest 6371, `BezgelorWorld.Scripts.BlademothersRefuge`).

  No capture holds it: it is a reconstruction from the client data and a retail recording
  (https://www.youtube.com/watch?v=KmENzJVhUa0&t=2949, the scene from 49:11 to 50:00).

  From the client data:

    * the actors are the creatures named for it, Creature2 50517 (Artemis), 50519 (Dorian), 50521 (Strain), 50523
      (Torine), 50525 (Tresayne) and 51609 (Sword Swipe). Their models share one origin and one timeline of six
      sequences, Cinematic_Misc_01 to 06 (ModelSequence 5645 to 5650), back to back over 48.167 s; whoever is not in a
      take is below the ground in it, so nobody has to be hidden;
    * every one of the models carries six cameras, numbers 7 to 12, one for each sequence. The cuts of the recording fall
      on the sequences' starts to within 0.1 s;
    * the lines are the texts 580716 to 580722, "Hmmm. Impressive." to "Prepare yourselves. The time has come."; the
      voice is five clips, SoundEvents Play_Cinematic_GC083_TresayneToria_01, 02, 03, 03b and 04 (VisualEffects 35599,
      35600, 35601, 42184 and 35602), and the effects bed Play_gc083_Tresayne_Intro_SoundFX (35598), with 21853 muting
      the game's audio as in the other cinematics.

  From the recording: when each line shows and when each clip starts (to a quarter of a second), and the fades.

  Derived: the origin. Tresayne's model sits at {3.93, 7.70, -62.25} from it in the first take, and the captured Tresayne
  (40958) at {2188.831, -706.8945, -3442.254}. An unnamed WorldLocation2, 40038, lies 0.7 m from the origin on the map.
  """
  use BezgelorWorld.Cinematic

  @origin {2184.898, -714.593, -3380.005}
  # A captured unit on an unrotated prop has this yaw.
  @angle 3.1415929794311523

  @tresayne 50_525
  @others [50_517, 50_519, 50_521, 50_523, 51_609]

  # {start (ms), the VisualEffect that plays the take's sequence, camera}
  @takes [
    {0, 11_096, 7},
    {5_467, 11_097, 8},
    {7_967, 11_098, 9},
    {21_033, 15_318, 10},
    {26_433, 15_319, 11},
    {29_467, 15_320, 12}
  ]
  @duration 48_167

  @lines [
    {580_716, 5_450, 7_950},
    {580_717, 8_100, 13_250},
    {580_718, 13_350, 16_750},
    {580_719, 16_850, 21_600},
    {580_720, 21_700, 25_500},
    {580_721, 25_600, 31_000},
    {580_722, 40_850, @duration}
  ]

  @effects_bed 35_598
  # {VisualEffect, start (ms)}: 03b is the second half of the line 03 begins ("What's this?").
  @voice [{35_599, 5_450}, {35_600, 8_000}, {35_601, 25_600}, {42_184, 27_000}, {35_602, 40_750}]
  @mute_game_audio 21_853

  @doc "The takes: `{start in ms, VisualEffect, camera}`."
  def takes, do: @takes

  @impl true
  def build(viewer) do
    tresayne = actor(@tresayne, 0x6, @angle, @origin)
    actors = [tresayne | for(creature <- @others, do: actor(creature, 0x6, @angle, @origin))]

    c =
      new(id: 83, duration: @duration, flags: 0x7, cancel: 2)
      |> start_transition(transition(0, 0x1, 2, 1000, 0, 1500))
      |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))

    c = Enum.reduce(actors, c, &add_actor(&2, &1, sequences()))
    c = Enum.reduce(@lines, c, fn {text, from, to}, c -> add_text(c, text, from, to) end)

    c
    |> add_camera(camera(tresayne))
    |> add_keyframes(
      [visual_effect(@mute_game_audio, viewer.guid), visual_effect(@effects_bed, viewer.guid)] ++
        for({effect, at} <- @voice, do: visual_effect(effect, viewer.guid, delay: at))
    )
  end

  defp sequences,
    do: for({start, effect, _camera} <- @takes, do: visual_effect(effect, 0, delay: start))

  # One camera from take to take, on Tresayne's model.
  defp camera(tresayne) do
    [{0, _, first} | rest] = @takes

    Enum.reduce(rest, actor_camera(tresayne, first, 0, true, 0), fn {start, _effect, number},
                                                                    camera ->
      camera
      |> camera_attach(tresayne, start, number)
      |> camera_transition(start, 0, 1500, 0, 1500)
    end)
  end
end
