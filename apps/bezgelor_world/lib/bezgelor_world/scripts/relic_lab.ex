defmodule BezgelorWorld.Scripts.RelicLab do
  @moduledoc """
  An Omni-Plasm Laboratory (`BezgelorWorld.Zone.RelicLabs`): the timer of the solo instance, the end
  of its nodes and the way out.

  The player arrives with the client's timer bar, Hazard 252 "Timer" ("Harvest as many relic nodes
  as you can before time runs out!", HazardType 4 Timer, `meterMaxValue` 119, `meterChangeRate` -1),
  sent as the Wurm Tunnel's is (`BezgelorWorld.Scripts.WurmTunnel`): ServerHazardList, then
  ServerHazardAction Enable, and again each second with the time left.

  When it runs out the unharvested nodes go (and the invisible units that gave them their "F"
  prompt). The client has no exit unit for the laboratories (a Wurm Tunnel has its Escape Rope), so
  `@out_after_ms` later the player is sent back to where they came in (designed,
  docs/design/designed-values.md, "Omni-Plasm Laboratories"). A gathered node does not come back
  (`Zone.Harvest`).

  A player who leaves (a teleport, a logout) loses the bar and the countdown stops; each countdown
  has its own number (`run`), so a tick or a send-off from a stopped one is dropped.
  """
  use BezgelorWorld.Script,
    map: [3262, 3284, 3300, 3301, 3302],
    kind: :instanced_map

  alias BezgelorProtocol.Packets.World.{ServerHazardAction, ServerHazardList}
  alias BezgelorWorld.Hazard

  require Logger

  @hazard 252
  @default_seconds 119
  # The invisible unit standing on each node (`Zone.Creatures`, harvest_companion).
  @harvest_companion 6_153
  @out_after_ms 5_000

  @doc "The timer's length in seconds: Hazard 252's `meterMaxValue`."
  def seconds do
    case Hazard.entry(@hazard) do
      %{meterMaxValue: max} when is_number(max) and max > 0 -> trunc(max)
      _ -> @default_seconds
    end
  end

  @doc "How long after the time is up the player is sent out, in ms (designed)."
  def out_after_ms, do: @out_after_ms

  @impl true
  def on_load(_ctx), do: {[], %{left: nil, run: 0}}

  @impl true
  def on_add_to_map(%{type: :player, guid: guid, name: name}, ctx) do
    case timer_state(ctx) do
      %{left: nil} = state ->
        left = seconds()
        run = Map.get(state, :run, 0) + 1
        Logger.info("[RelicLab] #{name} arrives in world #{ctx.world_id}: #{left} s")

        {[{:packet, guid, list(left)}, action(guid, ServerHazardAction.enable()), tick(run)],
         state |> Map.put(:left, left) |> Map.put(:run, run)}

      %{left: left} = state when left > 0 ->
        {[{:packet, guid, list(left)}, action(guid, ServerHazardAction.enable())], state}

      _ ->
        :ok
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid, name: name}, ctx) do
    case timer_state(ctx) do
      %{left: left} = state when is_integer(left) ->
        Logger.info("[RelicLab] #{name} leaves world #{ctx.world_id}: the timer stops")

        # The empty list alone, as in the Wurm Tunnel: a ServerHazardAction for a hazard the client
        # no longer lists fails the message.
        {[{:packet, guid, %ServerHazardList{hazards: []}}],
         state |> Map.put(:left, nil) |> Map.put(:run, Map.get(state, :run, 0) + 1)}

      _ ->
        :ok
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_timer(:tick, run, ctx) do
    case timer_state(ctx) do
      %{left: left, run: ^run} = state when is_integer(left) and left > 0 ->
        count_down(state, ctx)

      _ ->
        :ok
    end
  end

  def on_timer(:out, run, ctx) do
    case timer_state(ctx) do
      %{left: 0, run: ^run} = state ->
        Logger.info("[RelicLab] Players sent out of world #{ctx.world_id}")
        {[{:leave_instance, :players}], state}

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp count_down(state, ctx) do
    left = state.left - 1

    if left > 0 do
      {[
         {:packet, :players, list(left)},
         {:packet, :players,
          %ServerHazardAction{hazard_id: @hazard, action: ServerHazardAction.updated()}},
         tick(state.run)
       ], %{state | left: left}}
    else
      Logger.info("[RelicLab] Time is up in world #{ctx.world_id}: the nodes left go")

      {[
         {:packet, :players, %ServerHazardList{hazards: []}},
         {:packet, :players,
          %ServerHazardAction{hazard_id: @hazard, action: ServerHazardAction.remove()}},
         {:timer, :out, @out_after_ms, state.run}
       ] ++ despawn_nodes(ctx), %{state | left: 0}}
    end
  end

  defp tick(run), do: {:timer, :tick, 1_000, run}

  # Every node of the laboratory's data, and the companions that stand on them.
  defp despawn_nodes(ctx) do
    nodes = BezgelorWorld.Zone.RelicLabs.node_ids(ctx.world_id)

    for id <- [@harvest_companion | nodes], do: {:despawn, {:creature_id, id}}
  end

  defp timer_state(ctx), do: ctx.state || %{left: nil, run: 0}

  defp action(guid, action),
    do: {:packet, guid, %ServerHazardAction{hazard_id: @hazard, action: action}}

  defp list(left) do
    %ServerHazardList{
      hazards: [
        ServerHazardList.hazard(
          hazard_id: @hazard,
          type: 4,
          meter: left * 1.0,
          max: seconds() * 1.0
        )
      ]
    }
  end
end
