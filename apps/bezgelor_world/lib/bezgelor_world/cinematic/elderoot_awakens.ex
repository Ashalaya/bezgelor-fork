defmodule BezgelorWorld.Cinematic.ElderootAwakens do
  @moduledoc """
  "GC036 - Elderoot Awakens" (Cinematic 36, Everstar Grove): the Elderoot tree wakes up. Played when
  the player uses the Espernetic Interface for "Waking Elderoot" (quest 6302,
  `BezgelorWorld.Scripts.ElderootCinematics`).

  No capture holds it: it is a reconstruction from the client data, ported from the NexusForever
  server of the Wildstarproject (`ElderootAwakens.cs`), where it was played in game.

  From the client data:

    * the tree's model (Cine_EverstarGrove_ElderrootAwakened_EXPORT_elderoot.m3, the map prop
      1616496) has the sequence "Cinematic_Misc_19", 1.6 s to 21.6 s of the rig's timeline, its
      change from asleep to awake: this cinematic, 20 s. VisualEffect 20016 plays it on a unit;
    * the sequence is cut in two, 15.6 s and 4.3 s, the lengths of the world 990 Spline2 cameras
      12356 (15.567 s) and 12358 (4.0 s), both starting at the tree's origin; 12358 is the shot of
      Elderoot's face that GC037 opens with;
    * the sound is VisualEffect 27299 (type 7, a sound event), with 21853 muting the game's audio
      as in every cinematic of the zone (`BezgelorWorld.Cinematic.EverstarGroveOnCreate`).

  The tree is a cinematic actor bound to the prop (Creature2 51063, "Elderoot Invisible Enraged FX -
  Q6302", the unit the captures place beside the tree), which plays the sequence. The player's own
  character, hidden with every unit when a cinematic starts, is shown again at 50 ms: it stands on
  the platform. Guessed: the cut between the two cameras on the boundary of the sequences (15.667 s).
  """
  use BezgelorWorld.Cinematic

  alias BezgelorProtocol.Packets.World

  @origin {-338.65405, -909.6348, -3263.0547}
  @tree 51_063
  @tree_prop 1_616_496
  @awakening_sequence 20_016
  @mute_game_audio 21_853
  @awakened_sound 27_299

  # The end of Misc_02 (21.6 s - 1.6 s) and the white-out after it.
  @scene 20_000
  @duration @scene + 1300

  @shots [{12_356, 0}, {12_358, 15_667}]

  @impl true
  def build(viewer) do
    tree = actor(@tree, 0x6, nil, @origin, prop: @tree_prop)

    c =
      new(id: 36, duration: @duration, flags: 0x7, cancel: 2)
      |> start_transition(transition(0, 0x1, 2, 1000, 0, 1500))
      |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))
      |> add_actor(tree, [visual_effect(@awakening_sequence)])

    @shots
    |> Enum.reduce(c, fn {spline, delay}, c ->
      cut = if delay == 0, do: 1500, else: 500

      add_camera(
        c,
        spline_camera(spline, 0, delay, 1.0) |> camera_transition(delay, 0, cut, 0, cut)
      )
    end)
    |> add_keyframes([
      %World.ServerCinematicActorVisibility{delay: 50, unit_id: viewer.guid, hide: false},
      visual_effect(@mute_game_audio, viewer.guid),
      visual_effect(@awakened_sound, viewer.guid)
    ])
  end
end
