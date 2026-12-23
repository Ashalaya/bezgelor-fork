defmodule BezgelorWorld.Scripts.QuestHoldouts do
  @moduledoc """
  Starts the quest steps that are a holdout (`BezgelorData.QuestHoldouts`): "Defend the Gate" when the quest is
  accepted, "Ravenous Dusk" when the charge is used, "Gallow's Departed" when Chronicler Holt is talked to, the two of
  "Last One In, Shut the Door" when their console is used, "The Lifeblood Pool" when Alchemist Polovic is talked to,
  "Gruesome Secrets" when the corpse beside Agent Marcus is investigated. The run is `BezgelorWorld.Scripts.PathHoldout`,
  one for a step at a time, loaded under `{:quest_holdout, objective_id}`: it takes in the players on the step who are
  near, and does the step for them when the last wave has come and every attacker is dead.

  A player on the step who is alive at its place (`return_range/0`) starts it too, `retry_ms/0` after the last one ended
  at the earliest: one that was lost or left, or one that has not run for that player yet (say the quest was taken far
  from the place). Where it starts with a unit, the step of the quest that counts using it or talking to it must be done
  for that player ("Ravenous Dusk": armed the charge; "The Lifeblood Pool": spoke with Alchemist Polovic;
  "Gruesome Secrets": investigated the corpse). No recording shows such a start: that is designed, as is the range. Where no step of the quest says that the unit was used
  ("Gallow's Departed"), only using it again starts one.

  It is bound to worlds 22, 51 and 1061; in a world with no record it does nothing.

  A unit used out of its turn (the second console before the first one's attackers are dead) starts nothing.

  It also has what is said outside a run (`BezgelorData.QuestHoldouts`): the lines to a player on the step who comes
  within that range (`retry_ms/0` after they were last said at the earliest), those after the victory, what somebody of
  the scene mutters while a player whose step is not done is within that range, and the people of the scene leaving their
  poses.

  A player whose client can still be on the loading screen (`BezgelorWorld.Zone.Arrival`) does not start one by standing
  at its place.
  """
  use BezgelorWorld.Script, map: [22, 51, 1061]

  alias BezgelorData.QuestHoldouts
  alias BezgelorProtocol.Packets.World.{ServerSpellVisualEffectRemoveList, ServerSpellVisualListAdd}
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PathHoldout

  @accepted 1
  @check_ms 2_000
  @return_range 20.0
  @retry_ms 10_000
  # (nearer than this to its place, a unit that walked during a run has not left it)
  @home_m 0.5

  def return_range, do: @return_range
  def retry_ms, do: @retry_ms

  @doc "The players near the holdout whose quest is on its step, alive."
  @spec players(Context.t(), QuestHoldouts.t(), float()) :: [non_neg_integer()]
  def players(ctx, holdout, range) do
    for %{guid: guid} <- Context.players_in_range(ctx, holdout.position, range),
        on_step?(ctx, guid, holdout),
        do: guid
  end

  @doc "Is the holdout's step the player's to do: its quest accepted, the steps it waits for done, itself not?"
  @spec on_step?(Context.t(), non_neg_integer(), QuestHoldouts.t()) :: boolean()
  def on_step?(ctx, guid, holdout), do: active?(ctx, guid, holdout, step(holdout))

  @doc "The action that says a line of a holdout: in the chat and over the head, or the bubble alone."
  def say(%{bubble: true} = line),
    do: {:say, {:creature_id, line.creature_id}, {:line, line.text_id}}

  def say(line), do: {:say, {:creature_id, line.creature_id}, {:text_id, line.text_id}}

  @impl true
  def on_load(ctx) do
    holdouts = QuestHoldouts.in_world(ctx.world_id)
    # (a world without one has nothing to check)
    timers = if holdouts == [], do: [], else: [{:timer, :check, @check_ms}]

    looks =
      for %{look: %{idle: idle}} = h <- holdouts,
          do: {:keep_stand_state, {:creature_id, QuestHoldouts.starter(h)}, idle}

    {timers ++ looks, %{ended: %{}, near: %{}, greeted: %{}, mutters: %{}}}
  end

  @impl true
  def on_quest_state_change(%{guid: guid}, quest_id, @accepted, _old, ctx) do
    for %{quest_id: ^quest_id, start: :accept} = h <- QuestHoldouts.in_world(ctx.world_id),
        action <- start(ctx, h, guid),
        do: action
  end

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  # (the use may not be counted yet when this runs)
  @impl true
  def on_activate(%{guid: guid}, %{creature_id: creature_id}, kind, ctx) do
    for %{start: {how, ^creature_id}} = h <- QuestHoldouts.in_world(ctx.world_id),
        kind in kinds(how),
        in_turn?(ctx, guid, h),
        action <- start(ctx, h, guid),
        do: action
  end

  # How the client says that a unit was used, or talked to.
  defp kinds(:use), do: [:activate, :plain]
  defp kinds(:talk), do: [:interact, :activate, :plain]

  @impl true
  def on_timer(:check, _data, ctx) do
    s = state(ctx)

    here =
      for h <- QuestHoldouts.in_world(ctx.world_id),
          do: {h, Enum.filter(players(ctx, h, @return_range), &past_loading?(ctx, &1))}

    starts =
      for {h, guids} <- here,
          rested?(s.ended[h.objective_id], now(ctx)),
          guid = Enum.find(guids, &begun?(ctx, &1, h)),
          action <- start(ctx, h, guid),
          do: action

    # (nobody is greeted while the holdout runs, nor within `@retry_ms` of the last greeting, whoever it was for)
    greeted =
      for {h, guids} <- here,
          guids -- Map.get(s.near, h.objective_id, []) != [],
          not Context.running?(ctx, {:quest_holdout, h.objective_id}),
          rested?(s.greeted[h.objective_id], now(ctx)),
          do: h

    greetings = for h <- greeted, action <- lines(h, :approach), do: action
    near = for {h, [_ | _] = guids} <- here, into: %{}, do: {h.objective_id, guids}
    said = for h <- greeted, into: s.greeted, do: {h.objective_id, now(ctx)}
    {muttered, mutters} = mutter(ctx, s.mutters)

    {[{:timer, :check, @check_ms} | starts ++ greetings ++ muttered],
     %{s | near: near, greeted: said, mutters: mutters}}
  end

  # (a greeting stops when the holdout starts)
  def on_timer({:line, objective_id, _text_id}, line, ctx) do
    if line.on == :approach and Context.running?(ctx, {:quest_holdout, objective_id}),
      do: :ok,
      else: [say(line)]
  end

  # (they keep them when the next one has begun)
  def on_timer({:stand_up, objective_id, creature_id}, spell, ctx) do
    if Context.running?(ctx, {:quest_holdout, objective_id}),
      do: :ok,
      else: [{:remove_aura, {:creature_id, creature_id}, spell, :any}]
  end

  # Back to the place it was spawned at, and turned as it stood there; nothing when it has not left it (a run lost
  # before the walk).
  def on_timer({:go_back, objective_id, creature_id}, speed, ctx) do
    with false <- Context.running?(ctx, {:quest_holdout, objective_id}),
         [%{spawn_position: {_, _, _} = home} = unit | _] <- Context.creatures(ctx, creature_id),
         away when away > @home_m <- Context.distance(unit.position, home) do
      ms = max(round(1000 * away / speed), 1)
      front = front(home, unit.spawn_rotation)
      [{:move_to, {:creature_id, creature_id}, home, speed}, {:timer, {:home, objective_id, creature_id}, ms, front}]
    else
      _ -> :ok
    end
  end

  def on_timer({:home, objective_id, creature_id}, front, ctx) do
    if Context.running?(ctx, {:quest_holdout, objective_id}),
      do: :ok,
      else: [{:face, {:creature_id, creature_id}, front}]
  end

  def on_timer({:appear, objective_id, _creature_id}, {leaver, players}, ctx),
    do: appear(ctx, objective_id, leaver, Enum.filter(players, &Context.player(ctx, &1)))

  # The next leg of who goes off after a victory, from the point the last one ended at, or the end of the way.
  def on_timer({:leaver, _objective_id, _creature_id, _player} = tag, {leaver, from, [leg | path]}, ctx) do
    {to, speed, wait_ms} = leg(leg, leaver)
    walk_ms = max(round(1000 * Context.distance(from, to) / speed), 1)

    [
      {:move_to, {:spawned, tag}, to, speed},
      {:timer, tag, walk_ms + Holdout.scale(wait_ms), {leaver, to, path}}
      | gait(ctx, tag, leaver.gait, walk_ms)
    ]
  end

  def on_timer({:leaver, _objective_id, _creature_id, _player} = tag, {_leaver, _from, []}, _ctx),
    do: [{:despawn, {:spawned, tag}}]

  # (at the end of a walk)
  def on_timer({:gait_over, {:leaver, _objective_id, _creature_id, player}}, handles, _ctx),
    do: [{:packet, player, %ServerSpellVisualEffectRemoveList{effect_ids: handles}}]

  def on_timer(_name, _data, _ctx), do: :ok

  # The run's last word (`PathHoldout`).
  @impl true
  def on_signal({:quest_holdout_ended, objective_id}, {result, players}, ctx) do
    state = state(ctx)
    h = QuestHoldouts.get(objective_id)
    lines = if result == :success, do: lines(h, :won), else: []

    rise =
      for pose <- h.poses,
          do: {:timer, {:stand_up, objective_id, pose.creature_id}, Holdout.scale(pose.rise_ms), pose.spell}

    back =
      for walk <- h.walks,
          do: {:timer, {:go_back, objective_id, walk.creature_id}, Holdout.scale(walk.back_ms), walk.speed}

    leave = if result == :success, do: leave(ctx, h, players), else: []
    {leave ++ lines ++ rise ++ back, %{state | ended: Map.put(state.ended, objective_id, now(ctx))}}
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # Who appears after a victory, for each of its players alone, and goes off. Creature2 has no prerequisite for who sees
  # them: without `only_for` everybody there would see every player's copy.
  defp leave(ctx, %{leavers: leavers, objective_id: objective_id}, players) do
    Enum.flat_map(leavers, fn
      %{appear_ms: 0} = leaver ->
        appear(ctx, objective_id, leaver, players)

      leaver ->
        [{:timer, {:appear, objective_id, leaver.creature_id}, Holdout.scale(leaver.appear_ms), {leaver, players}}]
    end)
  end

  # (`body`: who gets up where an attacker fell. The body goes for everybody; the copies are for the players of the
  # victory alone.)
  defp appear(ctx, objective_id, leaver, players) do
    bodies = if leaver.body, do: Context.bodies(ctx, leaver.body), else: []
    at = appears_at(leaver, List.last(bodies))

    opts =
      for {key, value} <- [faction: leaver.faction, level: CreatureProperties.level(leaver.creature_id)],
          value != nil,
          into: facing(at, leaver.look),
          do: {key, value}

    come =
      for player <- players,
          tag = {:leaver, objective_id, leaver.creature_id, player},
          action <- [
            {:despawn, {:spawned, tag}},
            {:spawn, leaver.creature_id, at, Map.merge(opts, %{tag: tag, only_for: player})},
            # (nobody can fight them: an attacker's row can be fought under 219, Friendly To All, too)
            {:set_flags, {:spawned, tag}, %{untargetable: true, passive: true}},
            {:timer, tag, Holdout.scale(leaver.leave_ms), {leaver, at, leaver.path}}
            | stance(tag, leaver.emote)
          ],
          do: action

    for(body <- bodies, do: {:despawn, body.guid}) ++ come
  end

  # (an Emotes row that changes the stand state: the unit holds its animation where it stands, and puts its weapons away
  # when the row says so, `SheathWeapons`)
  defp stance(_tag, nil), do: []
  defp stance(tag, emote), do: [{:emote, {:spawned, tag}, emote, :silent}]

  # A walk drops that animation. VisualEffect 7019, on for the walk, bends the prisoner of "Gruesome Secrets" over it
  # (seen in the client). Their player alone sees them, and alone is sent it.
  defp gait(_ctx, _tag, nil, _walk_ms), do: []

  defp gait(ctx, {:leaver, _objective_id, _creature_id, player} = tag, visual_effect, walk_ms) do
    effects =
      for guid <- Context.spawned(ctx, tag),
          do: %{effect_id: :erlang.phash2({guid, visual_effect}), unit_id: guid, visual_effect_id: visual_effect}

    [
      {:packet, player, %ServerSpellVisualListAdd{effects: effects}},
      {:timer, {:gait_over, tag}, walk_ms, Enum.map(effects, & &1.effect_id)}
    ]
  end

  # Where the body lies, unless that is so far from the first point of the way that who gets up there would come late
  # for the rest of the scene.
  defp appears_at(%{path: [first | _]} = leaver, %{position: position}) do
    {to, _speed, _wait_ms} = leg(first, leaver)
    if Context.distance(position, to) <= leaver.body_within_m, do: position, else: leaver.at
  end

  defp appears_at(leaver, nil), do: leaver.at

  defp leg(%{to: to, speed: speed, wait_ms: wait_ms}, _leaver), do: {to, speed, wait_ms}
  defp leg(to, leaver), do: {to, leaver.speed, 0}

  # The yaw that faces a point, as `CreatureCombat.script_face/4` turns a unit to it.
  defp facing({x, _, z}, {lx, _, lz}), do: %{yaw: :math.atan2(-(lx - x), -(lz - z))}
  defp facing(_at, nil), do: %{}

  @doc "How long the nearest unit of a creature needs to a point at a speed, in ms."
  @spec walk_ms(Context.t(), pos_integer(), {number(), number(), number()}, number()) :: pos_integer()
  def walk_ms(ctx, creature_id, to, speed) do
    distances = for unit <- Context.creatures(ctx, creature_id), do: Context.distance(unit.position, to)
    max(round(1000 * Enum.min(distances, fn -> 0 end) / speed), 1)
  end

  # A point 10 m in front of a place, as a yaw faces (`CreatureCombat.script_face/4` takes it back to the yaw).
  defp front({x, y, z}, {yaw, _pitch, _roll}), do: {x - 10 * :math.sin(yaw), y, z - 10 * :math.cos(yaw)}

  defp lines(h, on) do
    for %{on: ^on} = line <- h.lines,
        do: {:timer, {:line, h.objective_id, line.text_id}, Holdout.scale(line.at_ms), line}
  end

  # One line at a time, at random, from each who mutters (`chatter`): `due` is when each speaks next, forgotten when
  # nobody is near. Looked at every `@check_ms`, so a line comes up to that much late.
  defp mutter(ctx, due) do
    speakers = for %{chatter: [_ | _]} = h <- QuestHoldouts.in_world(ctx.world_id), heard?(ctx, h), c <- h.chatter, do: c

    Enum.reduce(speakers, {[], %{}}, fn c, {said, next} ->
      {least, most} = c.every_ms

      case due[c.creature_id] do
        nil ->
          {said, Map.put(next, c.creature_id, now(ctx) + Holdout.scale(Enum.random(0..most)))}

        at ->
          if now(ctx) >= at do
            line = %{bubble: true, creature_id: c.creature_id, text_id: Enum.random(c.text_ids)}
            {[say(line) | said], Map.put(next, c.creature_id, now(ctx) + Holdout.scale(Enum.random(least..most)))}
          else
            {said, Map.put(next, c.creature_id, at)}
          end
      end
    end)
  end

  # Is somebody near whose step is not done, on the quest or not?
  defp heard?(ctx, h) do
    step = step(h)

    Enum.any?(Context.players_in_range(ctx, h.position, @return_range), &(not done?(ctx, &1.guid, h, step)))
  end

  defp rested?(nil, _now), do: true
  defp rested?(ended_at, now), do: now - ended_at >= Holdout.scale(@retry_ms)

  # Nothing when a run is going: that one takes the player in itself. Who starts it takes part, though their use of the
  # unit may not be counted yet, with the others on the step.
  defp start(ctx, h, guid) do
    near = for p <- Context.players_in_range(ctx, h.position, Holdout.join_range()), do: p.guid

    if guid in near do
      others = for other <- near, other != guid, on_step?(ctx, other, h), do: other
      args = %{plan: h, participants: [guid | others], position: h.position, beacon: nil}
      [{:start_script, {:quest_holdout, h.objective_id}, PathHoldout, args}]
    else
      []
    end
  end

  # Did the player do what starts the holdout? Taking the quest, or using the unit, which a step of its own counts
  # ("(Optional) Arm Chernobog's Last Charge" in "Ravenous Dusk"). With no such step the log cannot tell: the unit is used
  # again.
  defp begun?(_ctx, _guid, %{start: :accept}), do: true

  defp begun?(ctx, guid, h) do
    step = unit_step(h)
    step != nil and done?(ctx, guid, h, step)
  end

  # Is it the unit's turn: its own step ("Use the Exo-Lab Door Control Console 2") or the holdout's the one to do now?
  defp in_turn?(ctx, guid, h), do: Enum.any?([unit_step(h), step(h)], &active?(ctx, guid, h, &1))

  # (a player who has only just come in may have no log yet)
  defp active?(ctx, guid, h, step) do
    log = Context.quest_log(ctx, guid)
    step != nil and log != nil and QuestLog.objective_active?(log, h.quest_id, step)
  end

  defp done?(ctx, guid, h, step) do
    log = Context.quest_log(ctx, guid)
    log != nil and QuestLog.objective_complete?(log, h.quest_id, step)
  end

  # (one whose client can still be on the loading screen does not start it yet: `BezgelorWorld.Zone.Arrival`)
  defp past_loading?(ctx, guid), do: match?(%{arriving?: false}, Context.player(ctx, guid))

  # The index of the step that counts the unit it starts with, if one does.
  defp unit_step(%{start: {how, creature_id}, quest_id: quest_id}) do
    event = if how == :talk, do: :interact, else: :activate

    with {:ok, info} <- Info.get(quest_id) do
      Enum.find_index(info.objectives, &ObjectiveRules.matches?(&1, {event, creature_id}, MapSet.new()))
    else
      _ -> nil
    end
  end

  # The step's index in its quest.
  defp step(h) do
    with {:ok, info} <- Info.get(h.quest_id),
         do: Enum.find_index(info.objectives, &(&1.id == h.objective_id))
  end
end
