defmodule BezgelorWorld.Script.TimedHazard do
  @moduledoc """
  A timed spline hazard: now and then a group of runners spawns at the start of a few lanes (the
  client's splines), runs them once and leaves at their end; a runner that comes close enough to
  a live player can hit them (a spell, a scripted achievement). The Everstar Grove's dawngrazer
  stampede is one (`BezgelorWorld.Scripts.DawngrazerStampede`); a herd, a patrol that passes
  through or an ambush that runs in is the same pattern with other data.

  A hazard is data, a `%TimedHazard{}`, and a map script hands its hooks to the functions here:

      use BezgelorWorld.Script, map: [990]

      def hazard, do: %TimedHazard{name: "Stampede", tag: :stampede, ...}

      def on_load(ctx), do: TimedHazard.on_load(hazard(), ctx)
      def on_timer(name, data, ctx), do: TimedHazard.on_timer(hazard(), name, data, ctx)
      def update(elapsed, ctx), do: TimedHazard.update(hazard(), elapsed, ctx)
      def on_remove_from_map(entity, ctx), do: TimedHazard.on_remove_from_map(hazard(), entity, ctx)

  The fields:

    * `routes` - `[{name, lane spline ids, runners}]`; a route's runners set off together, one
      every `stagger_ms`, spread over its lanes in turn;
    * `creature_id`, `speed` (units/s), `flags` (`{:set_flags, ...}`, default passive and
      invulnerable: scenery, not creatures to hunt) and `aura` (a spell each runner casts on
      itself when it sets off, or nil);
    * `first_delay` and `interval` - `{low, high}` ms: a route's first run comes `first_delay`
      after the zone loads, the next ones `interval` apart;
    * `watch_range` - a route runs only while a player is within this distance of its first
      lane (every sixth point and its end); otherwise, and while its last run is still under
      way, it is checked again after `retry_ms`;
    * `hit_spell` (cast by the runner at the player), `award` (a scripted achievement,
      `{:award, ...}`), `hit_distance` (horizontal) and `hit_height` (vertical): what a runner
      does to a live player it comes that close to, at most once every `hit_cooldown_ms` per
      player; no hit when both `hit_spell` and `award` are nil;
    * `linger_ms` - a runner leaves this long after the time its lane takes at `speed`;
    * `tag` - runners are spawned with the tag `{tag, route, index}`; `name` prefixes the log
      lines (`[name]`) and `group` names a route's run in them ("a herd of 9").

  Each run is a pending queue of zone timers: `{:check, route}` decides whether the route runs
  and plans the next check; `{:set_off, route, i}` spawns runner `i` (`i * stagger_ms` after the
  check) and plans its `{:gone, tag}`; `{:gone, tag}` removes it. The script's state is
  `%{runners: %{tag => %{route: name}}, hit: %{player guid => ready again at}}`.
  """

  require Logger

  alias BezgelorData.Store
  alias BezgelorWorld.Script.Context

  @enforce_keys [:name, :tag, :creature_id, :routes, :speed]
  defstruct [
    :name,
    :tag,
    :creature_id,
    :routes,
    :speed,
    group: "group",
    aura: nil,
    flags: %{passive: true, invulnerable: true},
    first_delay: {15_000, 45_000},
    interval: {75_000, 135_000},
    retry_ms: 10_000,
    stagger_ms: 350,
    linger_ms: 2_000,
    watch_range: 100.0,
    hit_spell: nil,
    award: nil,
    hit_distance: 2.5,
    hit_height: 4.0,
    hit_cooldown_ms: 4_000
  ]

  @type t :: %__MODULE__{}

  @doc "A lane's points, in the client's order."
  def lane(spline_id) do
    for n <- Store.get_spline_nodes(spline_id), do: {n.position0, n.position1, n.position2}
  end

  @doc "A path's length (units)."
  def length_of(points) do
    points
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [a, b] -> Context.distance(a, b) end)
    |> Enum.sum()
  end

  @doc "How long a runner stays out on a lane before it leaves (ms)."
  def run_ms(%__MODULE__{} = h, points),
    do: round(length_of(points) / h.speed * 1000) + h.linger_ms

  @doc "Whether a runner at `runner` hits a player at `player`."
  def hit?(%__MODULE__{} = h, {rx, ry, rz}, {px, py, pz}) do
    :math.sqrt((rx - px) * (rx - px) + (rz - pz) * (rz - pz)) <= h.hit_distance and
      abs(ry - py) <= h.hit_height
  end

  @doc "The route `name`: `{name, lanes, runners}`."
  def route(%__MODULE__{routes: routes}, name), do: List.keyfind(routes, name, 0)

  # -- hooks -----------------------------------------------------------------------

  @doc "`on_load/1`: each route's first check, an empty state."
  def on_load(%__MODULE__{} = h, _ctx) do
    timers = for {name, _, _} <- h.routes, do: {:timer, {:check, name}, between(h.first_delay)}
    {timers, %{runners: %{}, hit: %{}}}
  end

  @doc "`on_timer/3`: a route's check, a runner setting off, a runner leaving."
  def on_timer(h, name, data, ctx)

  def on_timer(%__MODULE__{} = h, {:check, name}, _data, ctx) do
    {^name, lanes, count} = route(h, name)
    s = Context.state(ctx)

    cond do
      Enum.any?(s.runners, fn {_tag, r} -> r.route == name end) ->
        [{:timer, {:check, name}, h.retry_ms}]

      not watched?(h, ctx, lanes) ->
        [{:timer, {:check, name}, h.retry_ms}]

      true ->
        Logger.info("[#{h.name}] a #{h.group} of #{count} runs the #{name} path")

        [
          {:timer, {:check, name}, between(h.interval)}
          | for(i <- 0..(count - 1), do: {:timer, {:set_off, name, i}, max(i * h.stagger_ms, 1)})
        ]
    end
  end

  def on_timer(%__MODULE__{} = h, {:set_off, name, i}, _data, ctx) do
    {^name, lanes, _} = route(h, name)
    points = lane(Enum.at(lanes, rem(i, length(lanes))))
    tag = {h.tag, name, i}
    s = Context.state(ctx)

    actions =
      [
        {:spawn, h.creature_id, hd(points), %{tag: tag}},
        {:set_flags, {:spawned, tag}, h.flags},
        h.aura && {:apply_aura, {:spawned, tag}, h.aura},
        {:patrol, {:spawned, tag}, tl(points), %{speed: h.speed, mode: :one_shot}},
        {:timer, {:gone, tag}, run_ms(h, points)}
      ]
      |> Enum.reject(&is_nil/1)

    {actions, %{s | runners: Map.put(s.runners, tag, %{route: name})}}
  end

  def on_timer(%__MODULE__{}, {:gone, tag}, _data, ctx) do
    s = Context.state(ctx)
    {[{:despawn, {:spawned, tag}}], %{s | runners: Map.delete(s.runners, tag)}}
  end

  def on_timer(%__MODULE__{}, _name, _data, _ctx), do: :ok

  @doc "`update/2`: runners that reach live players hit them."
  def update(%__MODULE__{hit_spell: nil, award: nil}, _elapsed, _ctx), do: :ok

  def update(%__MODULE__{} = h, _elapsed, ctx) do
    s = Context.state(ctx)

    if s.runners == %{} do
      :ok
    else
      now = Context.now(ctx)

      runners =
        for tag <- Map.keys(s.runners),
            guid <- Context.spawned(ctx, tag),
            %{position: {_, _, _}} = c <- [Context.creature(ctx, guid)],
            do: c

      {actions, s} =
        Enum.reduce(Context.players(ctx), {[], s}, fn player, acc ->
          if player.alive?, do: player_near_runners(h, player, runners, now, acc), else: acc
        end)

      if actions == [], do: :ok, else: {actions, s}
    end
  end

  @doc "`on_remove_from_map/2`: a player who leaves is forgotten."
  def on_remove_from_map(%__MODULE__{}, %{guid: guid}, ctx) do
    s = Context.state(ctx)
    {[], %{s | hit: Map.delete(s.hit, guid)}}
  end

  def on_remove_from_map(%__MODULE__{}, _entity, _ctx), do: :ok

  # -- internals -------------------------------------------------------------------

  defp player_near_runners(h, player, runners, now, {actions, s}) do
    guid = player.guid

    runner =
      ready?(s.hit, guid, now) &&
        Enum.find(runners, &hit?(h, &1.position, player.position))

    if runner do
      Logger.info("[#{h.name}] #{player.name} is run over")

      # The runner casts the hit spell at the player: a creature's spell with no telegraph hits
      # its primary target (Spell.Caster).
      hits =
        [
          h.hit_spell && {:apply_aura, guid, h.hit_spell, runner.guid},
          h.award && {:award, guid, h.award}
        ]
        |> Enum.reject(&is_nil/1)

      {hits ++ actions, %{s | hit: Map.put(s.hit, guid, now + h.hit_cooldown_ms)}}
    else
      {actions, s}
    end
  end

  # (zone time is monotonic and can be negative: no entry means ready)
  defp ready?(until, guid, now) do
    case Map.get(until, guid) do
      nil -> true
      at -> at <= now
    end
  end

  # A player within the watch range of a point of the route's first lane (every sixth, and its end).
  defp watched?(h, ctx, [first | _]) do
    points = lane(first)
    marks = Enum.take_every(points, 6) ++ [List.last(points)]

    Enum.any?(Context.players(ctx), fn p ->
      Enum.any?(marks, &(Context.distance(&1, p.position) <= h.watch_range))
    end)
  end

  defp between({low, high}), do: low + :rand.uniform(high - low + 1) - 1
end
