defmodule BezgelorWorld.Scripts.PathHoldout do
  @moduledoc """
  A Soldier holdout run (PathMission type 0) as a zone script, loaded on demand
  by `BezgelorWorld.Zone.PathHooks` when a Soldier activates the holdout's
  beacon (or by `/c path holdout <mission>`), under the key
  `{:path_holdout, mission_id}`, owned by the beacon unit. The rules are in
  `BezgelorWorld.Path.Holdout`; this module runs them on the scripting layer:
  waves are `:spawn` actions (tag `:wave`), the clock is script timers, the
  holdout window is ServerPathSoldierHoldoutStatus / NextWave / Death / End
  `:packet`s to the participants, and a win completes the mission for each
  participant (`{:path_mission, guid, mission_id, :complete}`).

  Args: `%{mission_id, plan, participants: [guid], position, beacon}`.
  Signals: `{:join, guid}` (a Soldier activated the beacon: another joins, one in it gets the status again),
  `:cancel` (GM / portal).

  A quest step that is a holdout runs here too, started by `BezgelorWorld.Scripts.QuestHoldouts` under
  `{:quest_holdout, objective_id}`: `plan` is a `BezgelorData.QuestHoldouts` one, with no `mission_id`. What differs:

    * the participants are the players on the step: the area check takes in those who come near and lets go those who
      dropped the quest, and a win does the step for each;
    * the plan's ring lies on the ground and its lines are said while it runs;
    * its attackers can come from points of their own, and a while after their wave is announced;
    * they are sent at the nearest player who takes part and can be attacked (a Soldier's at the nearest player of the
      zone), and can be sent again when they have nobody left to fight;
    * the people its plan names go to their places and take their poses (they cower, weep) while it runs;
    * the unit that started it is shown as in use to its players (the client offers it no more while it runs), and has
      the look its plan gives it meanwhile;
    * its attackers chase up to 80 m from where their fight began, not the default 40 m, and farther by the distance
      from its place to the farthest point its attackers come from;
    * the status before the first wave names no wave (`wave_index/1`);
    * the dead attackers stay as corpses when it ends;
    * who its players protect (its plan's `defend`) stand at places of their own, turned to the unit that started it (or its place), can cast a spell
      at the unit that started it meanwhile, and go when it ends, won or lost, at once or after they ran off; they can
      run in from points of their own as it starts;
    * where its plan says so (`defend_attacked`), its attackers go for them, not for the players, until a player hurts
      them. A creature's own AI fights players only, so this script walks them there, has them swing, and takes the
      health the swings cost (`attack_defenders/2`);
    * the map's scripts are told of the end (`{:quest_holdout_ended, objective_id}`): its reason and its players.
  """
  use BezgelorWorld.Script, name: "PathHoldout"

  require Logger

  alias BezgelorProtocol.Packets.World.{
    ServerPathSoldierHoldoutDeath,
    ServerPathSoldierHoldoutEnd,
    ServerPathSoldierHoldOutNextWave,
    ServerPathSoldierHoldoutStatus,
    ServerUnitInUse
  }

  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.QuestHoldouts
  alias BezgelorWorld.Zone.CreatureCombat

  @area_check_ms 2_000
  # How often the attackers who go for the defenders are looked at.
  @hunt_ms 500
  # Where one stands to swing at a defender, and how near it must be to swing (m).
  @swing_from 2.5
  @swing_reach 3.5
  # One on its way has come at least this much nearer since the last look (m).
  @nearer 0.5

  @impl true
  def on_load(ctx) do
    %{plan: plan, participants: participants, position: position} = args(ctx)
    now = now(ctx)

    state = %{
      mission: args(ctx)[:mission_id],
      plan: plan,
      position: position,
      participants: MapSet.new(participants),
      wave: 0,
      killed: MapSet.new(),
      defend_dead: MapSet.new(),
      started_at: now,
      wave_at: now,
      next_wave_at: now + Holdout.initial_delay_ms(plan),
      # (a wave was announced whose attackers are still to come)
      coming: false,
      starter: starter(plan, position, ctx),
      # (each defender's place in the plan, and what each attacker who goes for one is about)
      posts: %{},
      hunts: %{},
      mode: :initial_delay,
      done: false
    }

    Logger.info("[PathHoldout] #{label(state)} started with #{length(participants)} player(s)")

    :telemetry.execute([:bezgelor, :path, :holdout, :started], %{count: 1}, telemetry(state))

    defend =
      if Holdout.defend?(plan),
        do: defenders(plan, position, look_at(state.starter, position, ctx)),
        else: []

    limit =
      case Holdout.max_time_ms(plan) do
        nil -> []
        ms -> [{:timer, :time_up, ms}]
      end

    actions =
      defend ++
        scene(plan, position) ++
        [{:timer, :wave, Holdout.initial_delay_ms(plan)}, {:timer, :area, @area_check_ms}] ++
        limit ++ status(state, ctx) ++ starter_in_use(state, state.participants, true) ++ starter_looks(plan)

    {actions, state}
  end

  # Who the players protect: a Soldier's beside the beacon; a quest's at their places, turned to the unit it starts with
  # (where its plan has a cast, the cast turns them to it) or to its place, in the window, and at work on that unit
  # where its plan says so.
  defp defenders(%{defend_at: [_ | _] = places} = plan, _position, look) do
    # (those who run in look where they run)
    stand =
      case plan.defend_arrive do
        %{from: from} -> Enum.zip(from, places)
        nil -> for at <- places, do: {at, look}
      end

    spawns =
      for {c, {at, look}} <- Enum.zip(plan.defend, stand),
          do: {:spawn, c, at, own_level(%{tag: :defend, yaw: facing(at, look)}, c)}

    hunt = if plan.defend_attacked, do: [{:timer, :attack_defenders, @hunt_ms}], else: []

    cast =
      case plan.defend_cast do
        %{after_ms: ms} -> [{:timer, :defenders_cast, Holdout.scale(ms)}]
        nil -> []
      end

    # (the status sent as it starts is made before they are there: the window lists them from the next one)
    spawns ++ [{:timer, :status, 1}, {:timer, :defenders_come, 1} | cast] ++ hunt
  end

  defp defenders(plan, position, _look),
    do:
      for(c <- plan.defend, do: {:spawn, c, offset(position, 4.0), own_level(%{tag: :defend}, c)})

  # The defenders are there: which place is whose, and those who appear elsewhere run to theirs. The attackers' swings
  # must not put them in a fight (a creature's fight with a creature ends at once, and it runs home): what the swings
  # cost is taken from their health instead. Nor do they start one with a player their faction is hostile to.
  defp defenders_come(%{plan: %{defend_at: at} = plan} = s, ctx) do
    starts = if plan.defend_arrive, do: plan.defend_arrive.from, else: at

    posts =
      for unit <- Context.spawned(ctx, :defend),
          %{position: here} <- [Context.creature(ctx, unit)],
          into: %{},
          do: {unit, nearest_index(starts, here)}

    unhurt = if plan.defend_attacked, do: [{:set_flags, {:spawned, :defend}, %{invulnerable: true, passive: true}}], else: []
    {unhurt ++ defenders_run(plan, posts, ctx), %{s | posts: posts}}
  end

  defp nearest_index(points, here) do
    {_, i} = points |> Enum.with_index() |> Enum.min_by(fn {point, _} -> Context.distance(point, here) end)
    i
  end

  defp defenders_run(%{defend_arrive: %{speed: speed}} = plan, posts, ctx) do
    for {unit, i} <- posts,
        to = Enum.at(plan.defend_at, i),
        action <- [{:move_to, unit, to, speed}, {:timer, {:defender_there, unit}, run_ms(ctx, unit, to, speed), i}],
        do: action
  end

  defp defenders_run(_plan, _posts, _ctx), do: []

  # At its place it turns to its look and takes its pose.
  defp defender_there(%{look: look, pose: pose}, unit, i) do
    turn = if look, do: [{:face, unit, Enum.at(look, i)}], else: []
    kneel = if pose, do: [{:apply_aura, unit, pose}], else: []
    turn ++ kneel
  end

  # The pose they took is over when the run is.
  defp defenders_rise(%{plan: %{defend_arrive: %{pose: pose}}}) when is_integer(pose),
    do: [{:remove_aura, {:alive, {:spawned, :defend}}, pose, :any}]

  defp defenders_rise(_s), do: []

  # The attackers nobody fights go for the defenders: each picks one, runs to it and swings at it. One a player hurts
  # turns on the player by its own AI (it is `passive`: it starts no fight itself), and goes for a defender again when
  # that fight is over. One that crowd control incapacitates does nothing
  # meanwhile; a rooted one is not sent, but swings at a defender in reach.
  defp attack_defenders(s, ctx) do
    living =
      for unit <- Context.spawned(ctx, :defend),
          %{alive?: true} = view <- [Context.creature(ctx, unit)],
          into: %{},
          do: {unit, view}

    idle =
      for unit <- Context.spawned(ctx, :wave),
          %{alive?: true, ai_state: :idle} = view <- [Context.creature(ctx, unit)],
          do: Map.put(view, :held, Context.held(ctx, unit))

    hunts = Map.take(s.hunts, for(a <- idle, do: a.guid))

    {actions, hunts, _living} =
      Enum.reduce(idle, {[], hunts, living}, fn attacker, {actions, hunts, living} ->
        case prey(hunts, attacker.guid, living) do
          nil ->
            {actions, hunts, living}

          hunt ->
            {more, hunt, living} = hunt(s, attacker, hunt, living, now(ctx))
            {actions ++ more, Map.put(hunts, attacker.guid, hunt), living}
        end
      end)

    {actions ++ [{:timer, :attack_defenders, @hunt_ms}], %{s | hunts: hunts}}
  end

  # Whom an attacker goes for: the one it is after while that one lives, else one picked at random, first of those
  # nobody else is after.
  defp prey(hunts, attacker, living) do
    case hunts do
      %{^attacker => %{target: target} = hunt} when is_map_key(living, target) ->
        hunt

      _ ->
        taken = for {other, %{target: target}} <- hunts, other != attacker, do: target

        case {Map.keys(living) -- taken, Map.keys(living)} do
          {_, []} -> nil
          {[], all} -> new_hunt(Enum.random(all))
          {free, _} -> new_hunt(Enum.random(free))
        end
    end
  end

  defp new_hunt(target), do: %{target: target, away: nil, sent_at: nil, swings: 0, swing_at: nil}

  defp hunt(s, attacker, hunt, living, now) do
    target = living[hunt.target]
    away = Context.distance(attacker.position, target.position)

    cond do
      attacker.held == :incapacitated ->
        {[], %{hunt | away: nil}, living}

      away > @swing_reach ->
        # (one that comes nearer, and whose defender has moved less than 1 m since its last order, keeps its way; any
        # other is sent again, unless it is rooted)
        nearer? = hunt.away != nil and away < hunt.away - @nearer
        stands? = hunt.sent_at != nil and Context.distance(hunt.sent_at, target.position) < 1.0
        hunt = %{hunt | away: away}

        if (nearer? and stands?) or attacker.held == :rooted,
          do: {[], hunt, living},
          else:
            {[{:move_to, attacker.guid, short_of(target.position, attacker.position, away)}],
             %{hunt | sent_at: target.position}, living}

      hunt.swing_at == nil or now >= hunt.swing_at ->
        %{share: share, every_ms: every} = s.plan.defend_attacked
        health = max(target.health - max(round(target.max_health * share), 1), 0)
        hit = swing(attacker, hunt) ++ cry(s, hunt) ++ hurt(hunt.target, health)
        living = if health == 0, do: Map.delete(living, hunt.target), else: put_in(living[hunt.target].health, health)
        {hit, %{hunt | away: nil, sent_at: nil, swings: hunt.swings + 1, swing_at: now + every}, living}

      true ->
        {[], hunt, living}
    end
  end

  # The point on its way where it stands to swing.
  defp short_of({tx, ty, tz}, {x, y, z}, away) do
    part = @swing_from / away
    {tx + (x - tx) * part, ty + (y - ty) * part, tz + (z - tz) * part}
  end

  # (its model's auto-attacks in turn, as in a fight)
  defp swing(attacker, hunt) do
    case CreatureCombat.auto_attacks(attacker.creature_id) do
      [] -> []
      spells -> [{:cast, attacker.guid, Enum.at(spells, rem(hunt.swings, length(spells))), hunt.target}]
    end
  end

  defp cry(%{plan: %{defend_attacked: %{text_ids: [_ | _] = texts}}, posts: posts}, %{swings: 0, target: target}) do
    case Enum.at(texts, Map.get(posts, target, 0)) do
      [_ | _] = own -> [{:say, target, {:text_id, Enum.random(own)}}]
      _ -> []
    end
  end

  defp cry(_s, _hunt), do: []

  # (it can be hurt again for the hit that kills it)
  defp hurt(target, 0), do: [{:set_flags, target, %{invulnerable: false}}, {:set_health, target, 0}]
  defp hurt(target, health), do: [{:set_health, target, health}]

  # Where a quest's defenders look: the unit it starts with, else its place.
  defp look_at(starter, position, ctx) do
    case for(unit <- Enum.take(starter, 1), %{position: at} <- [Context.creature(ctx, unit)], do: at) do
      [at] -> at
      [] -> position
    end
  end

  # The yaw that faces a point, as `CreatureCombat.script_face/4` turns a unit to it.
  defp facing({x, _, z}, {lx, _, lz}), do: :math.atan2(-(lx - x), -(lz - z))

  # Each living defender casts the plan's spell at the unit that started it, and again as the cast ends.
  defp defenders_cast(%{done: true}), do: :ok

  defp defenders_cast(%{plan: %{defend_cast: %{spell: spell}}} = s) do
    casts =
      for unit <- Enum.take(s.starter, 1),
          do: {:cast, {:alive, {:spawned, :defend}}, spell, unit}

    [{:timer, :defenders_cast, cast_ms(spell)} | casts]
  end

  defp cast_ms(spell) do
    case BezgelorData.get_spell(spell) do
      {:ok, %{cast_time: ms}} when is_integer(ms) and ms > 0 -> ms
      _ -> 1_000
    end
  end

  # The units at its place a quest's holdout can be started with.
  defp starter(%{start: {_how, creature_id}}, position, ctx) do
    for unit <- Context.creatures(ctx, creature_id),
        Context.distance(unit.position, position) <= Holdout.join_range(),
        do: unit.guid
  end

  defp starter(_plan, _position, _ctx), do: []

  # Shown as in use to `players`, or free again: the client draws no marker over a unit in use and offers no use of it.
  # The recording of "Gallow's Departed" shows Chronicler Holt so while it runs.
  defp starter_in_use(s, players, in_use?) do
    for unit <- Map.get(s, :starter, []),
        player <- players,
        do: {:packet, player, %ServerUnitInUse{unit_id: unit, in_use: in_use?}}
  end

  # As it starts: its running look, until the end or as long as that look lasts.
  defp starter_looks(%{look: %{ms: ms}} = plan) when is_integer(ms),
    do: starter_look(plan, :running) ++ [{:timer, :look_over, Holdout.scale(ms)}]

  defp starter_looks(plan), do: starter_look(plan, :running)

  defp starter_look(%{look: %{} = look, start: {_how, creature_id}}, now),
    do: [{:keep_stand_state, {:creature_id, creature_id}, Map.fetch!(look, now)}]

  defp starter_look(_plan, _now), do: []

  # A pose is a spell's, not an emote: the client plays a Creature2 row's own animation over an emote, and four of the
  # five mourners of "Gallow's Departed" have one.
  defp poses(%{plan: %{poses: poses}, wave: 0}), do: for(%{at_ms: nil} = pose <- poses, do: take_pose(pose))
  defp poses(_s), do: []

  defp take_pose(pose), do: {:apply_aura, {:creature_id, pose.creature_id}, pose.spell}

  # Who goes to a place of their own, and who takes a pose at a time of their own, from its start on.
  defp moves(plan) do
    walks = for walk <- plan.walks, do: {:timer, {:walk, walk.creature_id}, Holdout.scale(walk.at_ms), walk}

    poses =
      for %{at_ms: ms} = pose when is_integer(ms) <- plan.poses,
          do: {:timer, {:pose, pose.creature_id}, Holdout.scale(ms), pose}

    walks ++ poses
  end

  # A quest holdout's ring on the ground and the lines said from its start on.
  defp scene(%{ring: ring} = plan, position) do
    # (entity type 10, Simple: its Creature2 CreationTypeEnum)
    opts = own_level(%{tag: :ring, entity_type: 10}, ring)
    ring = if ring, do: [{:spawn, ring, position, opts}], else: []
    ring ++ lines(plan, :start) ++ moves(plan)
  end

  defp scene(_plan, _position), do: []

  # The lines of a quest's holdout that go with `on` (`BezgelorData.QuestHoldouts`), each at its time.
  defp lines(%{lines: lines}, on),
    do: for(%{on: ^on} = line <- lines, do: {:timer, {:line, line.text_id}, Holdout.scale(line.at_ms), line})

  defp lines(_plan, _on), do: []

  # What is said as a wave's last attacker dies.
  defp cleared_lines(%{plan: %{lines: lines}, wave: wave}) do
    cleared = {:cleared, wave - 1}
    for %{on: ^cleared} = line <- lines, do: QuestHoldouts.say(line)
  end

  defp cleared_lines(_s), do: []

  # Who took the quest can stand well away from where its attackers come in (Kit Brinny, 33 m): they follow 80 m from
  # there, not the default 40 m, and farther by the distance from the place to the farthest point they come from
  # ("Gallow's Departed": 39 m), so that they reach a player at the run's edge on the far side.
  defp leash(plan) do
    if Holdout.quest?(plan) do
      leash = [{:set_leash, {:spawned, :wave}, Holdout.leave_range() + farthest_point(plan)}]
      # (those who go for the defenders start no fight with a player)
      if hunted?(plan), do: [{:set_flags, {:spawned, :wave}, %{passive: true}} | leash], else: leash
    else
      []
    end
  end

  # Do its attackers go for the defenders?
  defp hunted?(plan), do: Map.get(plan, :defend_attacked) != nil

  # How far the farthest point a quest's attackers come from lies from its place, on the ground (0 when they all come
  # in at the place).
  defp farthest_point(%{position: {px, _, pz}, waves: waves}) do
    for(
      %{from: from} <- waves,
      point <- from,
      point != nil,
      {x, z} <- on_ground(point),
      do: :math.sqrt((x - px) ** 2 + (z - pz) ** 2)
    )
    |> Enum.max(fn -> 0.0 end)
  end

  # Where on the ground a wave's point (`QuestHoldouts`, a wave's `from`) is.
  defp on_ground({x, z}), do: [{x, z}]
  defp on_ground({x, _y, z}), do: [{x, z}]

  # A quest's attackers, unless they go for its defenders, are sent at those who take part, not at whoever is nearest
  # to where they come in (the town's bank is nearer to the north point of "Gallow's Departed" than the coffin). One with nobody left to fight (dead,
  # out of the zone or out of reach) goes back there and can be sent again by the area check: that point can be too far
  # from the marker for it to notice a player there.
  defp engage(s),
    do: if(Holdout.quest?(s.plan) and not hunted?(s.plan), do: [{:engage, {:spawned, :wave}, MapSet.to_list(s.participants)}], else: [])

  @impl true
  def on_timer({:line, _text_id}, line, _ctx), do: [QuestHoldouts.say(line)]

  def on_timer({:pose, _creature_id}, pose, _ctx), do: [take_pose(pose)]

  def on_timer({:walk, creature_id}, walk, ctx) do
    who = {:creature_id, creature_id}

    turn =
      for %{look: {_, _, _} = look} <- [walk],
          ms <- [QuestHoldouts.walk_ms(ctx, creature_id, walk.to, walk.speed)],
          do: {:timer, {:turned, creature_id}, ms, look}

    [{:move_to, who, walk.to, walk.speed} | turn]
  end

  def on_timer({:turned, creature_id}, look, _ctx), do: [{:face, {:creature_id, creature_id}, look}]

  def on_timer(:wave, _data, ctx), do: release_wave(state(ctx), ctx)

  def on_timer(:look_over, _data, ctx), do: starter_look(state(ctx).plan, :idle)

  def on_timer(:defenders_cast, _data, ctx), do: defenders_cast(state(ctx))

  def on_timer(:status, _data, ctx) do
    s = state(ctx)
    if s.done, do: :ok, else: status(s, ctx)
  end

  def on_timer(:defenders_come, _data, ctx), do: defenders_come(state(ctx), ctx)

  def on_timer({:defender_there, unit}, i, ctx), do: defender_there(state(ctx).plan.defend_arrive, unit, i)

  def on_timer(:attack_defenders, _data, ctx) do
    s = state(ctx)
    if s.done, do: :ok, else: attack_defenders(s, ctx)
  end

  def on_timer({:defender_off, unit}, to, ctx),
    do: [{:move_to, unit, to, state(ctx).plan.defend_leave.speed}]

  # The defenders who ran off at the end are there: the run is over, and they go with it (`on_unload/1`).
  def on_timer(:defenders_gone, _data, _ctx), do: [{:finish}]

  def on_timer(:attackers, spawns, ctx) do
    s = state(ctx)
    {spawns ++ leash(s.plan) ++ engage(s), %{s | coming: false}}
  end

  def on_timer(:time_up, _data, ctx) do
    s = state(ctx)
    if Holdout.timed?(s.plan), do: finish(s, :success, ctx), else: finish(s, :fail_timeout, ctx)
  end

  def on_timer(:area, _data, ctx) do
    s = state(ctx)

    {stay, left} =
      Enum.split_with(s.participants, fn guid ->
        case Context.player(ctx, guid) do
          %{position: p} -> Context.distance(p, s.position) <= Holdout.leave_range() and taking_part?(s, ctx, guid)
          nil -> false
        end
      end)

    left = Enum.filter(left, &(Context.player(ctx, &1) != nil))
    leave_packets = for(guid <- left, do: {:packet, guid, ending(s, :fail_leave_area)}) ++ starter_in_use(s, left, false)

    come = for guid <- arrivals(s, ctx), guid not in stay, do: guid
    s = %{s | participants: MapSet.new(stay ++ come)}

    if MapSet.size(s.participants) == 0 do
      {actions, s} = finish(s, :fail_leave_area, ctx, notify: false)
      {leave_packets ++ actions, s}
    else
      joined = for(guid <- come, do: {:packet, guid, status_packet(s, ctx)}) ++ starter_in_use(s, come, true)
      {leave_packets ++ joined ++ engage(s) ++ [{:timer, :area, @area_check_ms}], s}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # A quest holdout is its step's players'; a Soldier joins at the beacon.
  defp arrivals(s, ctx),
    do: if(Holdout.quest?(s.plan), do: QuestHoldouts.players(ctx, s.plan, Holdout.join_range()), else: [])

  defp taking_part?(s, ctx, guid), do: not Holdout.quest?(s.plan) or QuestHoldouts.on_step?(ctx, guid, s.plan)

  @impl true
  def on_signal({:join, guid}, _data, ctx) do
    s = state(ctx)

    cond do
      s.done ->
        :ok

      # Already in it (the beacon pressed again, say after a reload): the status again, or nothing answers
      # (Algoroc 256: the second press of beacon 14050 got no ServerPathSoldierHoldoutStatus).
      MapSet.member?(s.participants, guid) ->
        [{:packet, guid, status_packet(s, ctx)}]

      true ->
        s = %{s | participants: MapSet.put(s.participants, guid)}
        {[{:packet, guid, status_packet(s, ctx)}], s}
    end
  end

  def on_signal(:cancel, _data, ctx), do: finish(state(ctx), :script_cancel, ctx)
  def on_signal(_name, _data, _ctx), do: :ok

  # The scripts were reloaded (`ScriptHooks.reloaded/2` unloads a run, which is no map binding): it ends here, or its
  # units would stay and a quest's next run would start beside them. A run that is over is not ended again.
  # Its defenders go with it: at its end, after their run-off, or at once on a reload whatever its plan says (the timers
  # of a run-off go with the script).
  @impl true
  def on_unload(ctx) do
    case state(ctx) do
      %{done: true} ->
        [{:despawn, {:spawned, :defend}}]

      s ->
        {actions, s} = finish(s, :script_cancel, ctx)
        {actions ++ [{:despawn, {:spawned, :defend}}], s}
    end
  end

  # A Soldier who leaves the zone (released to a Holo-Crypt, teleported, logged out) leaves the holdout now,
  # while the zone can still reach their client: the area check would only find them gone, and say nothing,
  # so their client kept the holdout open. The others go on; with nobody left it ends (FailLeaveArea).
  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    s = state(ctx)

    if MapSet.member?(s.participants, guid) and not s.done do
      s = %{s | participants: MapSet.delete(s.participants, guid)}
      left = {:packet, guid, ending(s, :fail_leave_area)}

      if MapSet.size(s.participants) == 0 do
        {actions, s} = finish(s, :fail_leave_area, ctx, notify: false)
        {[left | actions], s}
      else
        {[left], s}
      end
    else
      :ok
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :player, guid: guid}, _killer, ctx) do
    s = state(ctx)

    if MapSet.member?(s.participants, guid) and not s.done do
      death =
        for p <- s.participants,
            do: {:packet, p, %ServerPathSoldierHoldoutDeath{path_soldier_event_id: s.plan.event}}

      alive =
        Enum.any?(s.participants, fn p ->
          match?(%{alive?: true}, Context.player(ctx, p)) and p != guid
        end)

      if alive do
        death
      else
        {actions, s} = finish(s, :fail_death, ctx)
        {death ++ actions, s}
      end
    else
      :ok
    end
  end

  def on_unit_death(%{guid: guid}, _killer, ctx) do
    s = state(ctx)

    cond do
      s.done ->
        :ok

      guid in Context.spawned(ctx, :defend) ->
        s = %{s | defend_dead: MapSet.put(s.defend_dead, guid)}

        # (not by their number: a body that is gone is not among the spawned any more)
        if Enum.all?(Context.spawned(ctx, :defend), &MapSet.member?(s.defend_dead, &1)),
          do: finish(s, :fail_defence_death, ctx),
          else: {[], s}

      guid in Context.spawned(ctx, :wave) ->
        s = %{s | killed: MapSet.put(s.killed, guid)}
        cleared? = wave_cleared?(s, ctx)
        last? = s.wave >= Holdout.wave_count(s.plan)

        cond do
          not cleared? or Holdout.timed?(s.plan) ->
            {[], s}

          last? ->
            # (before the step is done: the client can hide who says it then)
            {ending, s} = finish(s, :success, ctx)
            {cleared_lines(s) ++ ending, s}

          true ->
            # (never later than the window's clock says)
            now = now(ctx)
            pause = min(Holdout.clear_pause_ms(s.plan), max(s.next_wave_at - now, 0))
            {cleared_lines(s) ++ [{:timer, :wave, pause}], %{s | next_wave_at: now + pause}}
        end

      true ->
        :ok
    end
  end

  # -- running -----------------------------------------------------------------------

  defp release_wave(%{done: true}, _ctx), do: :ok

  defp release_wave(s, ctx) do
    count = Holdout.wave_count(s.plan)

    if s.wave >= count do
      # Timed kinds keep the last wave's pressure until the time is up.
      :ok
    else
      now = now(ctx)
      attackers = for {c, _} = a <- Holdout.attackers(s.plan, s.wave), attackable?(c, s, ctx), do: a
      ring = Holdout.positions(s.position, s.wave, max(length(attackers), 1), Holdout.spawn_radius(s.plan))

      spawns =
        for {{creature, point}, place} <- Enum.zip(attackers, ring),
            do: spawn_attacker(s, creature, point, place)

      delay = if attackers == [], do: 0, else: Holdout.wave_delay_ms(s.plan, s.wave)

      come =
        if delay > 0,
          do: [{:timer, :attackers, delay, spawns}],
          else: spawns ++ leash(s.plan) ++ engage(s)

      boss = Holdout.boss_wave?(s.plan, s.wave)
      scene = poses(s) ++ lines(s.plan, {:wave, s.wave})
      s = %{s | wave: s.wave + 1, mode: :active, wave_at: now, coming: delay > 0}
      more? = s.wave < count
      between = Holdout.between_waves_ms(s.plan)
      s = %{s | next_wave_at: if(more?, do: now + between, else: 0)}

      Logger.debug(
        "[PathHoldout] #{label(s)} wave #{s.wave}/#{count} (#{length(attackers)} creatures)"
      )

      next =
        for p <- s.participants,
            do:
              {:packet, p,
               %ServerPathSoldierHoldOutNextWave{
                 path_soldier_event_id: s.plan.event,
                 wave_index: wave_index(s),
                 is_boss: if(boss, do: 1, else: 0)
               }}

      timer = if more?, do: [{:timer, :wave, between}], else: []

      # The wave last: the window writes "Holdout starting!" for a status and "Incoming!" for a wave
      # (PathSoldierMissions.lua), and the recording of "Defend the Gate" shows "Incoming!" at every wave.
      released = come ++ status(s, ctx) ++ next ++ scene ++ timer

      # The last wave has no attacker (the data tags none for 11 of 97 holdouts) and no earlier one is
      # alive: nothing is left to kill, so no death will ever clear it. The holdout is won now, instead
      # of failing at maxEventTime with nothing to fight.
      if attackers == [] and not more? and not Holdout.timed?(s.plan) and wave_cleared?(s, ctx) do
        {ending, s} = finish(s, :success, ctx)
        {released ++ ending, s}
      else
        {released, s}
      end
    end
  end

  # From its record's point.
  defp spawn_attacker(_s, creature, {_x, _y, _z} = point, _place),
    do: {:spawn, creature, point, own_level(%{tag: :wave}, creature)}

  # (on the ground there, at the holdout's height where the terrain is not near it)
  defp spawn_attacker(s, creature, {x, z}, _place) do
    {_, y, _} = s.position
    {:spawn, creature, {x, y, z}, own_level(%{tag: :wave, ground: true}, creature)}
  end

  # (a quest's come in beside its place, at its height: the terrain can lie under the floor of a building)
  defp spawn_attacker(s, creature, nil, place) do
    soldier? = not Holdout.quest?(s.plan)
    {:spawn, creature, place, own_level(%{tag: :wave, aggro: soldier?, ground: soldier?}, creature)}
  end

  # Can a participant attack the creature? The data tags a wave's creatures by the mission's description, and
  # some are the faction's own people (mission 662's only attacker, "Tempest Refuge Militia", is an Exile NPC
  # for an Exile mission). The server refuses a player's hit on a unit its faction is friendly to
  # (`Faction.units_hostile?/2`, the rule combat uses; a holdout's waves are `kill_target?` so a neutral one
  # can be fought), so a wave of them could never be cleared and the holdout ended FailTimeOut. They are left out.
  defp attackable?(creature, s, ctx) do
    case CreatureProperties.faction(creature) do
      nil ->
        true

      faction ->
        unit = %{type: :creature, faction: faction, creature_id: creature}

        factions = for g <- s.participants, p = Context.player(ctx, g), is_integer(p.faction), do: p.faction

        factions == [] or
          Enum.any?(factions, &BezgelorWorld.Faction.units_hostile?(%{type: :player, faction: &1, reputation: %{}}, unit))
    end
  end

  # Is every creature spawned so far for the waves dead (none spawned counts), with none still to come?
  defp wave_cleared?(s, ctx),
    do: not Map.get(s, :coming, false) and Enum.all?(Context.spawned(ctx, :wave), &MapSet.member?(s.killed, &1))

  defp finish(s, reason, ctx, opts \\ [])

  defp finish(%{done: true}, _reason, _ctx, _opts), do: :ok

  defp finish(s, reason, ctx, opts) do
    Logger.info("[PathHoldout] #{label(s)} ended: #{reason} (wave #{s.wave})")

    :telemetry.execute(
      [:bezgelor, :path, :holdout, :ended],
      %{count: 1, waves: s.wave},
      Map.put(telemetry(s), :result, reason)
    )

    notify = if Keyword.get(opts, :notify, true), do: s.participants, else: []
    ends = for p <- notify, do: {:packet, p, ending(s, reason)}

    rewards = if reason == :success, do: for(p <- s.participants, do: reward(s, p)), else: []

    free = starter_in_use(s, notify, false) ++ starter_look(s.plan, :idle)

    {ends ++ free ++ rewards ++ clean_up(s, reason) ++ defenders_rise(s) ++ [{:cancel_timers} | defenders_go(s, ctx)],
     %{s | done: true, mode: :inactive}}
  end

  # A quest's defenders go with the end of the run (`on_unload/1`), or run off first where the plan says so: the run is
  # over when they are there.
  defp defenders_go(%{plan: %{defend_leave: %{} = leave}} = s, ctx) do
    runs =
      for unit <- Context.spawned(ctx, :defend),
          %{alive?: true, position: from} <- [Context.creature(ctx, unit)],
          do: {unit, off_to(leave, from, s.position)}

    ms = Enum.max(for({unit, to} <- runs, do: run_ms(ctx, unit, to, leave.speed)), fn -> 0 end)

    moves = for {unit, to} <- runs, do: {:timer, {:defender_off, unit}, Holdout.scale(leave.after_ms), to}
    moves ++ [{:timer, :defenders_gone, Holdout.scale(leave.after_ms) + ms}]
  end

  defp defenders_go(_s, _ctx), do: [{:finish}]

  # Where a defender runs to: the plan's point, or that far straight out from the place.
  defp off_to(%{to: {_, _, _} = to}, _from, _place), do: to

  defp off_to(%{distance: d}, {x, y, z}, {px, _, pz}) do
    away = max(:math.sqrt((x - px) ** 2 + (z - pz) ** 2), 0.1)
    {x + (x - px) / away * d, y, z + (z - pz) / away * d}
  end

  defp run_ms(ctx, unit, to, speed) do
    case Context.creature(ctx, unit) do
      %{position: from} -> max(round(1000 * Context.distance(from, to) / speed), 1)
      _ -> 0
    end
  end

  defp reward(%{plan: %{objective_id: objective}}, player), do: {:advance_objective, player, objective, 1}
  defp reward(s, player), do: {:path_mission, player, s.mission, :complete}

  # A quest's attackers lie where they fell (the recording shows the last wave's bodies after the victory).
  defp clean_up(%{plan: %{objective_id: objective}} = s, reason),
    do: [
      {:despawn, {:alive, {:spawned, :wave}}},
      {:despawn, {:spawned, :ring}},
      {:signal, :map, {:quest_holdout_ended, objective}, {reason, MapSet.to_list(s.participants)}}
    ]

  defp clean_up(_s, _reason), do: [{:despawn, {:spawned, :wave}}, {:despawn, {:spawned, :defend}}]

  defp label(%{plan: %{objective_id: objective, quest_id: quest}}), do: "Quest #{quest} (objective #{objective})"
  defp label(s), do: "Mission #{s.mission}"

  defp telemetry(%{plan: %{objective_id: objective}}), do: %{objective_id: objective}
  defp telemetry(s), do: %{mission_id: s.mission}

  defp ending(s, reason),
    do: %ServerPathSoldierHoldoutEnd{
      path_soldier_event_id: s.plan.event,
      reason: Holdout.result(reason)
    }

  defp status(s, ctx), do: for(p <- s.participants, do: {:packet, p, status_packet(s, ctx)})

  defp status_packet(s, ctx) do
    now = now(ctx)

    %ServerPathSoldierHoldoutStatus{
      path_soldier_event_id: s.plan.event,
      units: for(g <- Context.spawned(ctx, :defend), do: %{unit_id: g, value: 0}),
      unit_id: Map.get(args(ctx), :beacon) || 0,
      is_boss: if(Holdout.boss_wave?(s.plan, max(s.wave - 1, 0)) and s.wave > 0, do: 1, else: 0),
      mode: Holdout.mode(s.mode),
      delay_time: elapsed_ms(s, now),
      wave_index: wave_index(s),
      max_defend_health: 0.0,
      max_auxiliary_health: 0.0,
      start_time_offset: max(now - s.started_at, 0)
    }
  end

  # What the client reads in the status (WildStar64.exe; GitHub #1823, #1501). The handler
  # 0x1406163a0 keeps `delay_time` as time already run, not time left: a timed kind in Active
  # (PathSoldierEventType 2, 3, 6, 8: the 0x14c mask) takes `now - delay_time` as the clock's start,
  # any other status takes `delay_time` as run at receipt (+4) from that moment (+8). Its
  # `GetElapsedTime` (0x140682f40) is +4 - +8 + now, capped at `GetMaxTime` (0x140616b80): a timed
  # kind's maxEventTime; else initialSpawnTime in InitialDelay, maxTimeBetweenWaves between waves,
  # and from the last wave on (types 0, 1, 5) maxEventTime counted from `start_time_offset` instead.
  # The window shows max - elapsed. So a timed holdout's run is since its start, matching the
  # `:time_up` timer here; another kind's is since its last wave (or its start, before the first).
  # Sending the time to the next wave restarted a timed holdout's clock at every wave and put its
  # zero apart from the real end.
  defp elapsed_ms(s, now) do
    since =
      if Holdout.timed?(s.plan) or s.wave == 0,
        do: s.started_at,
        else: Map.get(s, :wave_at, s.started_at)

    max(now - since, 0)
  end

  # `wave_index` is the client's number of the last wave released (`Holdout.wave_number/2`): the client counts the
  # different PathSoldierEventWave numbers up to it for `GetWavesReleased` (0x140616cf0) and for "last wave" (equal to
  # the event's wave count, +0x90). For an event numbered from 0, the count in its place makes the last wave come one
  # early.
  #
  # Before a quest holdout's first wave it is -1, no wave: the client then counts every wave (its
  # comparison is unsigned) and its clock shows the whole event's time, "Next wave in: 2:59" running from
  # the start, as the retail recording of "Defend the Gate" does. With 0 it would count down initialSpawnTime.
  defp wave_index(%{wave: 0, plan: %{quest_id: _}}), do: 0xFFFFFFFF
  defp wave_index(s), do: Holdout.wave_number(s.plan, s.wave)

  defp offset({x, y, z}, d), do: {x + d, y, z}

  # The event's units fight at their own Creature2 level, not the beacon's (a
  # scripted spawn otherwise takes its owner's): the beacon is a world object
  # whose level means nothing. A captured beacon has no Level stat, so it had
  # the template's random placeholder, and Fire in the Sky's (1361) level 5
  # attackers came at 9 and 10 against level 4 Soldiers (bez-450).
  defp own_level(opts, creature_id) do
    case CreatureProperties.level(creature_id) do
      nil -> opts
      level -> Map.put(opts, :level, level)
    end
  end
end
