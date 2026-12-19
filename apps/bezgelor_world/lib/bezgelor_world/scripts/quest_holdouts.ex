defmodule BezgelorWorld.Scripts.QuestHoldouts do
  @moduledoc """
  Starts the quest steps that are a holdout (`BezgelorData.QuestHoldouts`): "Defend the Gate" when the quest is
  accepted, "Ravenous Dusk" when the charge is used. The run is `BezgelorWorld.Scripts.PathHoldout`, one for a step at
  a time, loaded under `{:quest_holdout, objective_id}`: it takes in the players on the step who are near, and does the
  step for them when the last wave has come and every attacker is dead.

  A player on the step who is alive at its place (`return_range/0`) starts it too, `retry_ms/0` after the last one ended
  at the earliest: one that was lost or left, or one that has not run for that player yet (say the quest was taken far
  from the place). For "Ravenous Dusk" that player must have armed the charge. Neither quest's recording shows such a start:
  that is designed, as is the range.

  A player whose client can still be on the loading screen (`BezgelorWorld.Zone.Arrival`) does not start one by standing
  at its place.
  """
  use BezgelorWorld.Script, map: [51]

  alias BezgelorData.QuestHoldouts
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Quest.{Info, QuestLog}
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

  @doc "Is the holdout's step the player's to do: its quest accepted, the step not done?"
  @spec on_step?(Context.t(), non_neg_integer(), QuestHoldouts.t()) :: boolean()
  def on_step?(ctx, guid, holdout) do
    Context.quest_state(ctx, guid, holdout.quest_id) == @accepted and
      progress(ctx, guid, holdout) == 0
  end

  @impl true
  def on_load(ctx) do
    # (a world without one has nothing to check)
    timers =
      if QuestHoldouts.in_world(ctx.world_id) == [],
        do: [],
        else: [{:timer, :check, @check_ms}]

    {timers, %{ended: %{}}}
  end

  @impl true
  def on_quest_state_change(%{guid: guid}, quest_id, @accepted, _old, ctx) do
    for %{quest_id: ^quest_id, start: :accept} = h <- QuestHoldouts.in_world(ctx.world_id),
        action <- start(ctx, h, guid),
        do: action
  end

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  # The use may not be counted yet when this runs, so the step before is not asked for.
  @impl true
  def on_activate(%{guid: guid}, %{creature_id: creature_id}, kind, ctx)
      when kind in [:activate, :plain] do
    for %{start: {:use, ^creature_id}} = h <- QuestHoldouts.in_world(ctx.world_id),
        action <- start(ctx, h, guid),
        do: action
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:check, _data, ctx) do
    ended = state(ctx).ended

    starts =
      for h <- QuestHoldouts.in_world(ctx.world_id),
          rested?(ended[h.objective_id], now(ctx)),
          guid =
            Enum.find(
              players(ctx, h, @return_range),
              &(begun?(ctx, &1, h) and past_loading?(ctx, &1))
            ),
          action <- start(ctx, h, guid),
          do: action

    [{:timer, :check, @check_ms} | starts]
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The run's last word (`PathHoldout`).
  @impl true
  def on_signal({:quest_holdout_ended, objective_id}, _result, ctx) do
    state = state(ctx)
    {[], %{state | ended: Map.put(state.ended, objective_id, now(ctx))}}
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp rested?(nil, _now), do: true
  defp rested?(ended_at, now), do: now - ended_at >= Holdout.scale(@retry_ms)

  # Nothing when a run is going: that one takes the player in itself.
  defp start(ctx, h, guid) do
    nearby = players(ctx, h, Holdout.join_range())

    if guid in nearby do
      args = %{plan: h, participants: nearby, position: h.position, beacon: nil}
      [{:start_script, {:quest_holdout, h.objective_id}, PathHoldout, args}]
    else
      []
    end
  end

  # Did the player do what starts the holdout? Taking the quest, or using the unit: the steps before it ("(Optional)
  # Arm Chernobog's Last Charge" in "Ravenous Dusk").
  defp begun?(_ctx, _guid, %{start: :accept}), do: true

  defp begun?(ctx, guid, h) do
    log = Context.quest_log(ctx, guid)
    Enum.all?(0..(step(h) - 1)//1, &QuestLog.objective_complete?(log, h.quest_id, &1))
  end

  # (one whose client can still be on the loading screen does not start it yet: `BezgelorWorld.Zone.Arrival`)
  defp past_loading?(ctx, guid), do: match?(%{arriving?: false}, Context.player(ctx, guid))

  defp progress(ctx, guid, h),
    do: Enum.at(Context.quest_objectives(ctx, guid, h.quest_id) || [], step(h) || 0)

  # The step's index in its quest.
  defp step(h) do
    with {:ok, info} <- Info.get(h.quest_id),
         do: Enum.find_index(info.objectives, &(&1.id == h.objective_id))
  end
end
