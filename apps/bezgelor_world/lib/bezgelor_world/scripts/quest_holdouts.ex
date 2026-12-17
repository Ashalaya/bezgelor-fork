defmodule BezgelorWorld.Scripts.QuestHoldouts do
  @moduledoc """
  Starts the quest steps that are a holdout (`BezgelorData.QuestHoldouts`): "Defend the Gate" when the quest is
  accepted, "Ravenous Dusk" when the charge is used, "Gallow's Departed" when Chronicler Holt is talked to, the two of
  "Last One In, Shut the Door" when their console is used. The run is `BezgelorWorld.Scripts.PathHoldout`, one for a step
  at a time, loaded under `{:quest_holdout, objective_id}`: it takes in the players on the step who are near, and does the
  step for them when the last wave has come and every attacker is dead.

  A player on the step who is alive at its place (`return_range/0`) starts it too, `retry_ms/0` after the last one ended
  at the earliest: one that was lost or left, or one that has not run for that player yet (say the quest was taken far
  from the place). Where it starts with a unit, that player must have used it ("Ravenous Dusk": armed the charge). No
  recording shows such a start: that is designed, as is the range. Where no step of the quest says that the unit was used
  ("Gallow's Departed"), only using it again starts one.

  A unit used out of its turn (the second console before the first one's attackers are dead) starts nothing.

  It also has what is said outside a run (`BezgelorData.QuestHoldouts`): the lines to a player on the step who comes
  within that range (`retry_ms/0` after they were last said at the earliest), those after the victory, what somebody of
  the scene mutters while a player whose step is not done is within that range, and the people of the scene leaving their
  poses.

  A player whose client can still be on the loading screen (`BezgelorWorld.Zone.Arrival`) does not start one by standing
  at its place.
  """
  use BezgelorWorld.Script, map: [51]

  alias BezgelorData.QuestHoldouts
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PathHoldout

  @accepted 1
  @check_ms 2_000
  @return_range 20.0
  @retry_ms 10_000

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
      for %{look: %{idle: idle}, start: {:use, creature_id}} <- holdouts,
          do: {:keep_stand_state, {:creature_id, creature_id}, idle}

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
  def on_activate(%{guid: guid}, %{creature_id: creature_id}, kind, ctx)
      when kind in [:activate, :plain] do
    for %{start: {:use, ^creature_id}} = h <- QuestHoldouts.in_world(ctx.world_id),
        in_turn?(ctx, guid, h),
        action <- start(ctx, h, guid),
        do: action
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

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

  def on_timer(_name, _data, _ctx), do: :ok

  # The run's last word (`PathHoldout`).
  @impl true
  def on_signal({:quest_holdout_ended, objective_id}, result, ctx) do
    state = state(ctx)
    h = QuestHoldouts.get(objective_id)
    lines = if result == :success, do: lines(h, :won), else: []

    rise =
      for {creature, spell, ms} <- h.poses,
          do: {:timer, {:stand_up, objective_id, creature}, Holdout.scale(ms), spell}

    {lines ++ rise, %{state | ended: Map.put(state.ended, objective_id, now(ctx))}}
  end

  def on_signal(_name, _data, _ctx), do: :ok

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
  defp unit_step(%{start: {:use, creature_id}, quest_id: quest_id}) do
    with {:ok, info} <- Info.get(quest_id) do
      Enum.find_index(info.objectives, &ObjectiveRules.matches?(&1, {:activate, creature_id}, MapSet.new()))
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
