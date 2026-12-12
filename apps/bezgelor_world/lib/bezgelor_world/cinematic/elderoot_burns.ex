defmodule BezgelorWorld.Cinematic.ElderootBurns do
  @moduledoc """
  "GC037 - Elderoot Burns" (Cinematic 37, Everstar Grove): Elderoot starts to tell the Eldan's
  secrets, a Dominion blimp appears and destroys him. Played when the player listens to Elderoot for
  "Everything You Ever Wanted to Know" (quest 8784, `BezgelorWorld.Scripts.ElderootCinematics`).

  No capture holds it: it is a reconstruction from the client data, ported from the NexusForever
  server of the Wildstarproject (`ElderootBurns.cs`), where it was played and timed in game.

  From the client data:

    * Cinematic 37, and Elderoot's lines, the texts 578492 to 578496 ("Ah! My pain is relieved." to
      "I just wanted... to... (groans)"), in the block of GC035's 578488 to 578491;
    * the rigs of Art\\Cinematics\\Zones\\Everstar_Grove\\ElderootAwakened (blimp, camera, tree) share
      one 64.8 s timeline: "Cinematic_Misc_20", 27.6 s to 64.8 s (37.2 s), is this cinematic, played
      on a unit by VisualEffect 19480. It is cut in eight sequences whose lengths match the world 990
      Spline2 cameras 12367 to 12373 (6.133, 2.6, 2.9, 1.2, 3.7, 4.467 and 6.8 s), all starting at the
      tree's origin; the cameras cut on the boundaries of those sequences;
    * the blimp is Creature2 41217 ("GC037 - Elderoot Burns - Blimp"), the only actor of the
      cinematic in the creature table; the tree is a cinematic actor bound to the map's prop 1616496,
      as in `BezgelorWorld.Cinematic.ElderootAwakens`;
    * the sounds are VisualEffects of type 7: the four voice clips (30586, 40945, 40946, 40947), the
      effects bed (27194), the Chua's laugh (36776), and 21853 muting the game's audio.

  Measured or chosen in game on that server, and so guessed here: the first shot, Elderoot's face
  (12358, GC036's last camera) for 4 s, held from a memory of retail; the first reply lasts 10.5 s;
  the bed starts at 4 s so that its attack sound falls where a retail video shows the first missile
  hit the trunk (about 14.5 s); the roar at 14.6 s and the laugh at 24 s; the sky shot (the third,
  where Spline2 12368's camera is under the platform) replaced by a fixed camera 3 units above that
  camera and 5 back, looking along it; the last shot cut 2 s before the end of its sequence.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorProtocol.Packets.World

  @origin {-338.65405, -909.6348, -3263.0547}
  @blimp 41_217
  @tree 51_063
  @tree_prop 1_616_496
  @whole_sequence 19_480

  @mute_game_audio 21_853
  @bed 27_194
  @laugh 36_776
  @voices [30_586, 40_945, 40_946, 40_947]

  # The end of Misc_10 (64.8 s - 27.6 s), less 2 s, and the white-out after it.
  @scene 37_200
  @duration @scene + 1300 - 2000

  # Camera shots and when they start (ms): the boundaries of the sequences Misc_03 to Misc_10.
  @shots [
    {12_358, 0},
    {12_367, 4000},
    {:sky, 12_300},
    {12_369, 15_067},
    {12_370, 18_067},
    {12_371, 19_633},
    {12_372, 23_400},
    {12_373, 30_367}
  ]
  @sky_start 12_300
  @last_words_start 30_367
  @roar 14_600

  # Spline2 12368's camera (the mean of its nodes) and the way it looks.
  @sky_at {-389.76126, -897.1938, -3247.5256}
  @sky_forward {0.087, 0.804, -0.585}

  @impl true
  def build(viewer) do
    c =
      new(id: 37, duration: @duration, flags: 0x7, cancel: 2)
      |> start_transition(transition(0, 0x1, 2, 1000, 0, 1500))
      |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))
      |> add_actor(actor(@blimp, 0x6, 3.1415929794311523, @origin), [
        visual_effect(@whole_sequence)
      ])
      |> add_actor(actor(@tree, 0x6, nil, @origin, prop: @tree_prop), [
        visual_effect(@whole_sequence)
      ])
      |> add_text(578_492, 700, 4300)
      |> add_text(578_493, 4400, 10_900)
      |> add_text(578_494, @sky_start + 200, @sky_start + 1500)
      |> add_text(578_495, @roar, @roar + 4300)
      |> add_text(578_496, @last_words_start + 200, @last_words_start + 6000)

    [v1, v2, v3, v4] = @voices

    @shots
    |> Enum.zip(tl(Enum.map(@shots, &elem(&1, 1))) ++ [@scene])
    |> Enum.reduce(c, fn {{spline, delay}, next}, c ->
      cut =
        cond do
          delay == 0 -> 1500
          next - delay < 2000 -> 250
          true -> 500
        end

      add_camera(c, camera(spline, delay) |> camera_transition(delay, 0, cut, 0, cut))
    end)
    |> add_keyframes([
      %World.ServerCinematicActorVisibility{delay: 50, unit_id: viewer.guid, hide: false},
      visual_effect(@mute_game_audio, viewer.guid),
      visual_effect(@bed, viewer.guid, delay: 4000),
      visual_effect(@laugh, viewer.guid, delay: 24_000),
      visual_effect(v1, viewer.guid, delay: 500),
      visual_effect(v2, viewer.guid, delay: @sky_start + 100),
      visual_effect(v3, viewer.guid, delay: @roar),
      visual_effect(v4, viewer.guid, delay: @last_words_start + 100)
    ])
  end

  @doc "The fixed camera of the sky shot: `{position, point looked at}`."
  def sky_view do
    {fx, fy, fz} = normalize(@sky_forward)
    {bx, _, bz} = normalize({-fx, 0.0, -fz})
    {x, y, z} = @sky_at
    at = {x + bx * 5.0, y + 3.0, z + bz * 5.0}
    {ax, ay, az} = at
    {at, {ax + fx * 100.0, ay + fy * 100.0, az + fz * 100.0}}
  end

  defp camera(:sky, delay) do
    {at, target} = sky_view()

    [
      %World.ServerCinematicCameraPosVel{delay: delay, position: at},
      %World.ServerCinematicCameraPosVel{delay: delay, position: target, target: true}
    ]
  end

  defp camera(spline, delay), do: spline_camera(spline, 0, delay, 1.0)

  defp normalize({x, y, z}) do
    n = :math.sqrt(x * x + y * y + z * z)
    {x / n, y / n, z / n}
  end
end
