defmodule BezgelorWorld.Scripts.HorizonTeleporter do
  @moduledoc """
  "Horizon" (6959, Exile, level 12, Celestion): "Assemble the materials to build a Teleporter" (13759,
  index 3) is followed by "Wait as the Teleporter is constructed" (13760, index 4), an ActivateEntity of
  the invisible Building Teleporter 36601 (TargetGroup 7665), which gives the player nothing to use:
  retail's server script did the step.

  What retail did, from a recording of the quest (an Exile let's play of 2014, "Let's Play WildStar
  [Part 13] - Preparations for Ascent", 8:41 to 8:50): the player uses the Materials 36597 ("Building
  Teleporter", 1 s), the step turns to the wait while the construction plays, and 4.5 to 5 s later the
  step is done ("Quest: Wait as the Teleporter is constructed (Completed)") and the teleporter stands
  there. The player does not move. The client draws the rest from the quest state: 36601 is a build
  animation prop (PRP_BuildAnim_Generic_1x1: Default_Stand 6.7 s, Default_Death 3.3 s) that plays its
  Default_Death once 6959 is achieved or completed (prerequisite 14224), the Teleporter 36596 shows from
  then on and the Materials go (visibility prerequisites 14224 and 14225, `Zone.VisibilityGates`).

  So the wait is done `construction_ms/0` after the materials are in, wherever the player stands. A
  player held at the wait (a relog within those seconds, or a log from before) gets the same wait on
  entering a zone of the map, which a login does too; a construction under way is not started again.
  Coming up to 36601 does nothing. Switch `construction_wait_steps`. Logs `[Horizon]`.

  The construction shows from the wait on (`Zone.VisibilityGates`: in the recording there is none
  before the materials are used, and it stands in their place from then on). It goes from that player's
  view once its Default_Death has played
  (`dismantle_ms/0`), and is out of view on entering a zone while 6959 is achieved or completed: the
  client plays Default_Death for as long as the prop stands, so it must go, and the teleporter stands in
  its place (`designed_scenery.json`). It comes back if the quest goes back before that.
  """
  use BezgelorWorld.Script, map: 51

  require Logger

  alias BezgelorWorld.Script.Context

  @quest 6959
  @materials_index 3
  @wait_index 4
  @wait_objective 13_760
  @building 36_601
  @achieved 2
  @completed 3
  # From the recording: the step turns to the wait at 8:45 and is done at 8:49.5 to 8:50.
  @construction_ms 5_000
  # PRP_BuildAnim_Generic_1x1's Default_Death (ModelSequence 165): 20000 to 23333 ms of the model, and
  # the client plays it again for as long as the prop stands. In the game client the frame is down to
  # its smoke 2.5 s in: the prop goes before the second time begins.
  @dismantle_ms 3_000

  @doc "How long the construction takes after the materials are in (ms)."
  def construction_ms, do: @construction_ms

  @doc "How long the construction's last animation plays once the teleporter is built (ms)."
  def dismantle_ms, do: @dismantle_ms

  @doc "Is a player with this progress of 6959 (state, objective counts by index) held at the wait?"
  @spec at_wait?(integer() | nil, list() | nil) :: boolean()
  def at_wait?(1, objectives) when is_list(objectives),
    do:
      (Enum.at(objectives, @materials_index) || 0) >= 1 and
        (Enum.at(objectives, @wait_index) || 0) < 1

  def at_wait?(_state, _objectives), do: false

  @impl true
  def on_load(_ctx), do: {[], %{building: MapSet.new()}}

  @impl true
  def on_objective_update(player, @quest, @materials_index, progress, ctx) when progress >= 1,
    do: construct(player.guid, ctx)

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_enter_zone(player, _world_zone_id, ctx) do
    if Context.quest_state(ctx, player.guid, @quest) in [@achieved, @completed],
      do: [{:hide_from, player.guid, {:creature_id, @building}}],
      else: construct(player.guid, ctx)
  end

  # The quest taken back from achieved (abandoned, or reset by a GM): the construction is back.
  @impl true
  def on_quest_state_change(player, @quest, new, old, _ctx)
      when old in [@achieved, @completed] and new not in [@achieved, @completed],
      do: [{:show_to, player.guid, {:creature_id, @building}}]

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_timer({:constructed, guid}, _data, ctx) do
    state = %{building: MapSet.delete(building(ctx), guid)}

    if held?(ctx, guid) do
      Logger.info("[Horizon] the teleporter is built for #{guid}")

      {[
         {:advance_objective, guid, @wait_objective, 1},
         {:timer, {:dismantled, guid}, @dismantle_ms}
       ], state}
    else
      {[], state}
    end
  end

  def on_timer({:dismantled, guid}, _data, ctx) do
    if Context.quest_state(ctx, guid, @quest) in [@achieved, @completed],
      do: [{:hide_from, guid, {:creature_id, @building}}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # A construction under way runs on: entering another zone does not start it again.
  defp construct(guid, ctx) do
    building = building(ctx)

    if enabled?() and held?(ctx, guid) and not MapSet.member?(building, guid),
      do:
        {[{:timer, {:constructed, guid}, @construction_ms}],
         %{building: MapSet.put(building, guid)}},
      else: :ok
  end

  defp building(ctx), do: Map.get(Context.state(ctx) || %{}, :building, MapSet.new())

  defp held?(ctx, guid),
    do:
      at_wait?(
        Context.quest_state(ctx, guid, @quest),
        Context.quest_objectives(ctx, guid, @quest)
      )

  defp enabled?, do: Application.get_env(:bezgelor_world, :construction_wait_steps, true)
end
