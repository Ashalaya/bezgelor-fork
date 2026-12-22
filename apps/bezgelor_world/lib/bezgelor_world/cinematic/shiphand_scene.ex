defmodule BezgelorWorld.Cinematic.ShiphandScene do
  @moduledoc """
  What the arrival and departure cinematics of a Shiphand mission have in common (`OutpostM13Arrival`, `OutpostM13Departure`).

  Each is a set of models (the "GC" rows of Creature2) that share one origin and one clock: the sequence "Cinematic_Misc_00"
  (7832, played by VisualEffect 45237) runs each of them through the whole cinematic, and the camera model's attachments 7, 8, 9
  and so on are its shots. The scene fades in from black and out to black, and may be skipped.

  A prop of the map that would stand in the picture is taken out of it for as long as the scene runs: an actor of Creature2 34156
  "Generic Unit - Cinematic Active Prop Controller 1", which has no model to see, is bound to the prop (ActivePropId).
  """
  import BezgelorWorld.Cinematic

  @whole_sequence 45_237
  @mute_game_audio 21_853
  @prop_controller 34_156

  @doc "The unseen Creature2 that takes a map prop out of the picture."
  def prop_controller, do: @prop_controller

  @doc """
  Builds one. `scene`:

    * `:origin`, `:duration` (ms)
    * `:actors` - Creature2 ids, the camera first
    * `:shots` - `[{camera attachment, when it begins}]`
    * `:sound` - VisualEffect
    * `:fade` - `{in, out}` (ms)
    * `:texts` - `[{LocalizedText, from, until}]`, the subtitles
    * `:effects` - `[{VisualEffect, options}]` on the viewer
    * `:hidden_props` - `[{map prop, position}]`
  """
  def build(viewer, %{duration: duration, fade: {fade_in, fade_out}} = scene) do
    c =
      new(duration: duration, flags: 0x7, cancel: 2)
      |> start_transition(transition(0, 0x1, 2, fade_in, 0, fade_in))
      |> end_transition(transition(duration - fade_out, 0x0, 0, fade_out, 0, fade_out))

    # The models face the way a map prop without a rotation does: for a unit, a half turn.
    c =
      for creature <- scene.actors, reduce: c do
        c ->
          add_actor(c, actor(creature, 0x6, :math.pi(), scene.origin), [
            visual_effect(@whole_sequence)
          ])
      end

    c =
      for {prop, position} <- scene.hidden_props, reduce: c do
        c -> add_actor(c, actor(@prop_controller, 0x6, nil, position, prop: prop))
      end

    c =
      for {text, from, until} <- scene.texts, reduce: c, do: (c -> add_text(c, text, from, until))

    camera = get_actor(c, hd(scene.actors))

    shots =
      for {attachment, delay} <- scene.shots, reduce: [] do
        shots -> shots |> camera_attach(camera, delay, attachment) |> camera_transition(delay, 0)
      end

    c
    |> add_camera(shots)
    |> scale_transition(2, 1500, 0, 1500)
    |> add_keyframes(
      for({id, opts} <- scene.effects, do: visual_effect(id, viewer.guid, opts)) ++
        [visual_effect(@mute_game_audio, viewer.guid), visual_effect(scene.sound, viewer.guid)]
    )
  end
end
