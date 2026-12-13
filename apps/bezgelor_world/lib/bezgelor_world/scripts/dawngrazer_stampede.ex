defmodule BezgelorWorld.Scripts.DawngrazerStampede do
  @moduledoc """
  The dawngrazer stampede of the Everstar Grove (world 990): now and then a herd of Mysthoof
  Dawngrazers (Creature2 36165) runs along a path of the Mystwood Forest and knocks down the players
  it runs over, who get achievement 3500 "Hoofing It" (type 12). Nothing ran, so the achievement could not be had.

  From the client data:

    * Spell4 33658 "Dawngrazer Stampede - Everstar Grove - Knockdown" is a running dawngrazer's
      aura: 60 s, a flat +0.5 move speed (12 units/s at a creature's 8 units/s per 1.0 of speed),
      and two periodic proxies, the knockdown every 1.5 s and a camera shake every 2.5 s;
    * Spell4 33659 "Dawngrazer Stampede - Knockdown" knocks the players it reaches down for 1.5 s
      (CC state 8) and sends Ravel signal 17998 to those without achievement 3500; its area has
      no range (under 0.1 unit): a collision. Spell4 34052 "Camera Shake" reaches 50 units;
    * the client's splines hold the paths, used by nothing else: five parallel lanes (8004,
      8005, 8006, 10831, 10832, 577-680 units) from the grazing herd (around -728, -3153) to the
      north east, and three (13732-13734, about 290 units) through the pass by Tender Choshi
      (-510, -3052), where a walkthrough video of the zone's achievements says a stampede is
      sure to pass.

  This map script sends a herd down a path (`routes/0`) when a player is within `watch_range/0` of
  it, first 15-45 s after the zone loads, then every 75-135 s: runners spawn at the start of their
  lanes one after the other (`runner_interval_ms/0`), take the stampede aura (whose proxies are the
  knockdown and the camera shake), run the lane one-shot at `run_speed/0` and despawn at its end.
  Runners never aggro and take no
  damage: they are scenery, not creatures to hunt for experience and loot. A runner within `trample_distance/0` (horizontal, and `trample_height/0`
  vertical) of a live player has run them over: the script awards 3500 (`{:award, player, id}`),
  the server's side of the knockdown's Ravel signal, checked at most every
  `trample_cooldown_ms/0` per player.

  The knockdown's effects take the cast's telegraph targets (targetFlags 0x4) and the spell has no
  telegraph and no AoE constraints, so the aura's proxy finds no one; the script has the runner
  cast 33659 at the player it runs over instead.

  Designed (docs/design/designed-values.md, "Dawngrazer stampede"): that each group of lanes is
  one herd's run (the data links no lane to the creature), the herd sizes (15 and 9), the timings,
  the watch range and the collision distance; the speed and the spells are derived. Logs
  `[Stampede]`.

  The runner is the generic timed spline hazard (`BezgelorWorld.Script.TimedHazard`): this module
  holds the stampede's data (`hazard/0`) and hands its hooks to it.
  """
  use BezgelorWorld.Script, map: [990]

  alias BezgelorWorld.Script.TimedHazard

  @dawngrazer 36_165
  @stampede_aura 33_658
  @hoofing_it 3500

  @routes [
    {:mystwood_valley, [8004, 8005, 8006, 10_831, 10_832], 15},
    {:tender_choshi_pass, [13_732, 13_733, 13_734], 9}
  ]

  @hazard %TimedHazard{
    name: "Stampede",
    tag: :stampede,
    group: "herd",
    creature_id: @dawngrazer,
    routes: @routes,
    speed: 12.0,
    aura: @stampede_aura,
    flags: %{passive: true, invulnerable: true},
    first_delay: {15_000, 45_000},
    interval: {75_000, 135_000},
    retry_ms: 10_000,
    stagger_ms: 350,
    linger_ms: 2_000,
    watch_range: 100.0,
    hit_spell: 33_659,
    award: @hoofing_it,
    hit_distance: 2.5,
    hit_height: 4.0,
    hit_cooldown_ms: 4_000
  }

  @doc "The stampede as a timed spline hazard."
  def hazard, do: @hazard

  @doc "The paths: `{name, lane spline ids, runners}`."
  def routes, do: @routes

  @doc "A running dawngrazer's speed (units/s)."
  def run_speed, do: @hazard.speed

  @doc "Horizontal distance at which a runner runs a player over (units, between centres)."
  def trample_distance, do: @hazard.hit_distance

  @doc "Vertical distance above which a player is not run over (units)."
  def trample_height, do: @hazard.hit_height

  @doc "Distance to a path at which a player makes its herd run (units)."
  def watch_range, do: @hazard.watch_range

  @doc "Time between two runners of a herd setting off (ms)."
  def runner_interval_ms, do: @hazard.stagger_ms

  @doc "Least time between two collision checks that count for a player (ms)."
  def trample_cooldown_ms, do: @hazard.hit_cooldown_ms

  @doc "The achievement being run over awards."
  def achievement, do: @hoofing_it

  @doc "A lane's points, in the client's order."
  defdelegate lane(spline_id), to: TimedHazard

  @doc "A path's length (units)."
  defdelegate length_of(points), to: TimedHazard

  @doc "Whether a runner at `runner` runs over a player at `player`."
  def trample?(runner, player), do: TimedHazard.hit?(@hazard, runner, player)

  @impl true
  def on_load(ctx), do: TimedHazard.on_load(@hazard, ctx)

  @impl true
  def on_timer(name, data, ctx), do: TimedHazard.on_timer(@hazard, name, data, ctx)

  @impl true
  def update(elapsed, ctx), do: TimedHazard.update(@hazard, elapsed, ctx)

  @impl true
  def on_remove_from_map(entity, ctx), do: TimedHazard.on_remove_from_map(@hazard, entity, ctx)
end
