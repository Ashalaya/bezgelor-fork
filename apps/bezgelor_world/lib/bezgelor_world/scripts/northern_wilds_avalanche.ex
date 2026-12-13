defmodule BezgelorWorld.Scripts.NorthernWildsAvalanche do
  @moduledoc """
  The Northern Wilds avalanche (world 426): now and then snow and ice slide down the slope above
  the path from the Crash Site to the Ancient Tower and knock down the players they reach, who get
  achievement 3504 "Snow Smash" (type 12, World Zone 35 Northern Wilds). Nothing slid, so the
  achievement could not be had.

  From the client data:

    * Creature2 15615 "Avalanche - Northern Wilds - Explorer Event" (display 23446, faction 574);
    * Spline2 3873, 3915 and 3916 (world 426; 17, 16 and 14 nodes, 277, 321 and 199 units) run
      from the heights down to the path (World Zone 651, between the Crash Site, 645, and the
      Ancient Tower, 728);
    * Spell4 26298 "Knockdown - Avalanche Proxy" knocks a player down for 2.5 s (CC state 8),
      hurts them (magic), gives them 26327 and the hazard health-regeneration debuff 40192, and
      advances 3504 for those without it (an AchievementAdvance row, prerequisite 22511, which
      the server does not run: the script awards it). Its rows are refused while the
      target has 26327, "Knockdown - Avalanche Proxy Fluff (prevent reapplication)", which lasts
      2.5 s (prerequisite 4887);
    * the knockdown's effects take telegraph targets and it has no telegraph, as the stampede's
      knockdown (`BezgelorWorld.Scripts.DawngrazerStampede`): the avalanche casts it at the
      player it reaches.

  From the captured world data (NexusForever's world database, `creature_spawns.json`): 15615
  rides those three splines at 30 units/s, once (spawns 495-497); the other nine stand at their
  starts and ends. They are units of an Explorer event this server does not run, so the captured
  ones are not spawned (`BezgelorWorld.Zone.SceneProps.unrun_event?/1`): spawned, they sat as
  avalanches that never ended.

  This map script runs the slope as a timed spline hazard (`BezgelorWorld.Script.TimedHazard`):
  while a player is within the watch range of the first lane, three avalanches, one per spline,
  set off from the top, slide down once and leave at the bottom; one that comes close enough to a
  live player casts 26298 at them and awards 3504. Between slides the slope is empty.

  Designed (docs/design/designed-values.md, "Northern Wilds avalanche"): the three splines as one
  slide, the timings, the stagger, the watch range and the collision distance. Derived: the
  splines, the creature, the spells, the achievement and the per-player cooldown. Reference: the
  speed. Logs `[Avalanche]`.
  """
  use BezgelorWorld.Script, map: [426]

  alias BezgelorWorld.Script.TimedHazard

  @avalanche 15_615
  @knockdown 26_298
  @snow_smash 3504

  @routes [{:tower_path_slope, [3873, 3916, 3915], 3}]

  @hazard %TimedHazard{
    name: "Avalanche",
    tag: :avalanche,
    group: "slide",
    creature_id: @avalanche,
    routes: @routes,
    # reference: the captured spawns ride the splines at 30 units/s
    speed: 30.0,
    aura: nil,
    flags: %{passive: true, invulnerable: true},
    # guess: a slide 15-45 s after the zone loads, then every 60-120 s
    first_delay: {15_000, 45_000},
    interval: {60_000, 120_000},
    retry_ms: 10_000,
    # guess: the three set off 2 s apart
    stagger_ms: 2_000,
    linger_ms: 2_000,
    # guess: as the stampede
    watch_range: 100.0,
    hit_spell: @knockdown,
    award: @snow_smash,
    # guess: the range of [TEST] Spell4 26259 "Avalanche - Knockdown and Damage", whose proxy is
    # the knockdown; as high as it is wide
    hit_distance: 7.0,
    hit_height: 7.0,
    # derived: 26327 refuses a second knockdown for 2.5 s
    hit_cooldown_ms: 2_500
  }

  @doc "The avalanche as a timed spline hazard."
  def hazard, do: @hazard

  @doc "The slopes: `{name, lane spline ids, avalanches}`."
  def routes, do: @routes

  @doc "The achievement being caught by an avalanche awards."
  def achievement, do: @snow_smash

  @doc "The spell an avalanche casts at the player it reaches."
  def knockdown, do: @knockdown

  @impl true
  def on_load(ctx), do: TimedHazard.on_load(@hazard, ctx)

  @impl true
  def on_timer(name, data, ctx), do: TimedHazard.on_timer(@hazard, name, data, ctx)

  @impl true
  def update(elapsed, ctx), do: TimedHazard.update(@hazard, elapsed, ctx)

  @impl true
  def on_remove_from_map(entity, ctx), do: TimedHazard.on_remove_from_map(@hazard, entity, ctx)
end
