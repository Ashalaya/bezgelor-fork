defmodule BezgelorWorld.Cinematic.FallenStars do
  @moduledoc """
  "GC133" (Cinematic 133), the closing scene of "Fallen Stars" (9621, The Defile; `BezgelorWorld.Scripts.FallenStars`):
  the band is introduced on the camp's stage, one singer after another, and last the lead the player chose. One module
  for each lead, since a script names a cinematic by its module (`module/1`).

  A recording of the released game shows it with Morgano ([Sajjuuk, 2015](https://www.youtube.com/watch?v=mY0718xJaSU&t=4687),
  1:18:07 to 1:19:02). From there: which camera is on when, when each text shows, when the spotlights and bursts come (to
  half a second), who stands where in the crowd, and that the player dances in it.

  From the client's tables:

    * the cast: the creatures named "GC133 - Cinematic Spawn". Their dances are their own action sets
      (Creature2ActionSet), which the client plays from the moment they are there: the solo of each singer begins after
      3.9, 9.5, 20 and 28 s, the scene's own clock, and the cuts of the recording fall on it;
    * the places: the WorldLocation2 rows of the stage (47080 to 47084) and of the crowd (49078, 49080 to 49084). Projected
      along the cameras they lie where the recording shows the people;
    * the cameras: Spline2 21623 to 21630, 21632 and 21626, all at twice their pace, which the zoom in the still ones and
      the length of the flights give.

  Derived: the effects of the bursts (VisualEffect 24222) and of the player's dance (43356, what the crowd's action sets
  play), by their looks.
  """
  alias BezgelorWorld.Cinematic

  import BezgelorWorld.Cinematic, except: [packets: 2]

  # ms after the scene starts
  @duration 54_800
  @fade 800
  @cameras [
    {0, 21_623},
    {4_100, 21_627},
    {9_300, 21_628},
    {15_500, 21_624},
    {20_000, 21_629},
    {28_000, 21_630},
    {36_000, 21_625},
    {41_000, 21_632},
    {46_700, 21_626}
  ]
  @camera_pace 2.0

  @spotlight 65_305
  @burst 24_222
  @dance 43_356
  @mute_game_audio 21_853

  # "And now... Introducing..."
  @introducing {637_145, 2_000, 4_900}

  # Creature2, place and yaw, text with its times, spotlight on and off, burst.
  @singers [
    # Miss Starlight
    {65_358, {3999.942, -935.974, -4411.854}, -2.249, {615_437, 4_900, 7_900}, {3_400, 8_900},
     4_900},
    # Miss Silverglow
    {65_359, {3995.961, -935.978, -4415.004}, 3.128, {615_438, 9_600, 12_600}, {8_900, 17_200},
     9_400},
    # Miss Moonbeam
    {65_356, {3990.532, -935.977, -4408.093}, 2.82, {615_395, 20_000, 23_000}, {19_400, 28_000},
     19_900},
    # Miss Sunbeam
    {65_357, {3991.215, -935.974, -4413.074}, -2.237, {615_436, 28_000, 31_000}, {27_400, 37_400},
     27_900}
  ]

  @lead_at {3995.212, -935.974, -4409.966}
  @lead_yaw -2.761
  @lead_in 38_000
  @lead_light {36_900, 42_200}
  @lead_text {38_100, 42_000}

  # Avra Darkos and a Mordesh, Belle Walker and an Exile, and Krag Studrok beside the player.
  @crowd [
    {68_442, {3992.472, -936.591, -4402.106}, 2.996},
    {68_446, {3991.685, -936.705, -4400.93}, -0.193},
    {68_443, {4001.368, -936.591, -4404.685}, -1.476},
    {68_447, {4002.646, -936.591, -4405.33}, 2.296},
    {68_444, {3997.882, -936.625, -4399.397}, -1.199}
  ]
  @player_at {4000.033, -936.579, -4400.179}
  @player_yaw 1.548

  # The lead's Creature2 of the choice => the one of the scene, and the text that names them.
  @leads %{
    65_070 => {__MODULE__.Morgano, 65_071, 615_441},
    65_072 => {__MODULE__.Nicette, 65_073, 615_439},
    65_074 => {__MODULE__.Guyen, 65_075, 615_442}
  }

  @doc "The scene with the lead chosen by speaking with `creature_id`."
  def module(creature_id), do: @leads |> Map.fetch!(creature_id) |> elem(0)

  @doc "The scene's creature of the lead chosen by speaking with `creature_id`."
  def lead(creature_id), do: @leads |> Map.fetch!(creature_id) |> elem(1)

  @doc "Every one of the scenes."
  def modules, do: for({_creature_id, {module, _lead, _text}} <- @leads, do: module)

  @doc "How long it lasts (ms)."
  def duration_ms, do: @duration

  @doc false
  def scene(viewer, creature_id) do
    {_module, lead, text} = Map.fetch!(@leads, creature_id)
    {text_on, text_off} = @lead_text

    new(id: 133, duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, 750, 0, 1000))
    |> end_transition(transition(@duration - @fade, 0x0, 0, @fade, 0, 1000))
    |> each(@singers, &singer/2)
    |> each(@crowd, fn {creature, at, yaw}, c -> add_actor(c, actor(creature, 0x6, yaw, at)) end)
    # (creature 0 is a copy of the player)
    |> add_actor(actor(0, 0x7, @player_yaw, @player_at), [visual_effect(@dance)])
    |> light(@lead_at, @lead_light)
    |> late_actor(lead, @lead_yaw, @lead_at, @lead_in, [visual_effect(@burst, 0, delay: @lead_in)])
    |> subtitle(@introducing)
    |> each(@singers, fn {_, _, _, text, _, _}, c -> subtitle(c, text) end)
    |> add_text(text, text_on, text_off)
    |> each(@cameras, fn {at, spline}, c ->
      add_camera(
        c,
        spline_camera(spline, 0, at, @camera_pace) |> camera_transition(at, 0, 1500, 0, 1500)
      )
    end)
    |> add_keyframes(visual_effect(@mute_game_audio, viewer.guid))
  end

  defp each(c, list, fun), do: Enum.reduce(list, c, fun)
  defp subtitle(c, {text, from, to}), do: add_text(c, text, from, to)

  defp singer({creature, at, yaw, _text, light, burst}, c) do
    c
    |> add_actor(actor(creature, 0x6, yaw, at), [visual_effect(@burst, 0, delay: burst)])
    |> light(at, light)
  end

  defp light(c, at, {on, off}) do
    light = actor(@spotlight, 0x6, nil, at, delay: on)
    c |> add_actor(light) |> actor_visibility(light, off, true)
  end

  # (a delayed actor can only turn once it is there)
  defp late_actor(c, creature, yaw, at, delay, visuals) do
    actor = actor(creature, 0x6, nil, at, delay: delay)

    c
    |> add_actor(actor, visuals)
    |> add_keyframes(%BezgelorProtocol.Packets.World.ServerCinematicActorAngle{
      delay: delay,
      unit_id: actor.unit_id,
      angle: yaw
    })
  end

  for {creature_id, {module, _lead, _text}} <- @leads do
    defmodule module do
      @moduledoc false
      @behaviour Cinematic
      @creature_id creature_id

      @impl true
      def name, do: "FallenStars." <> (__MODULE__ |> Module.split() |> List.last())

      @impl true
      def build(viewer), do: BezgelorWorld.Cinematic.FallenStars.scene(viewer, @creature_id)
    end
  end
end
