defmodule BezgelorWorld.Scripts.WurmTunnel do
  @moduledoc """
  A Wurm Tunnel (`BezgelorWorld.Zone.OreWurms`): the timer of the solo instance and the end of its
  nodes.

  The player arrives with the client's timer bar, Hazard 103 "Timer" ("Harvest as many mining nodes
  as you can before time runs out!", HazardType 4 Timer, `meterMaxValue` 119, `meterChangeRate` -1:
  119 seconds that count down). The bar is sent as the Everstar Grove's radiation meter is
  (ServerHazardList, then ServerHazardAction Enable), and again each second with the time left.

  When it runs out the unharvested nodes go (and the invisible units that gave them their "F"
  prompt); the player stays and leaves by an Escape Rope (patch notes 2014-07-31: "Player will no
  longer be suddenly kicked out of a Wurm Tunnel once the timer runs out. Instead, all the
  unharvested nodes within the tunnel will despawn."). A gathered node does not come back
  (`Zone.Harvest`). The timer starts when the first player arrives; the instance is the player's
  own and new at each entry, so there is no second.

  A player who leaves the tunnel (an Escape Rope, a teleport, a logout) loses the bar, and the
  countdown stops: the next arrival starts it again from the full time. Each countdown has its own
  number (`run`), so a tick still on its way from a stopped one is dropped.

  Bound to every tunnel world of the client's World table (`Map\\MiningMicro<Zone>`); one without
  tunnel data is never entered.
  """
  use BezgelorWorld.Script,
    map: [3158, 3159, 3160, 3161, 3162, 3163, 3164, 3165, 3166, 3167, 3168, 3169, 3170, 3187, 3457],
    kind: :instanced_map

  alias BezgelorProtocol.Packets.World.{ServerHazardAction, ServerHazardList}
  alias BezgelorWorld.Hazard

  require Logger

  @hazard 103
  @default_seconds 119
  # The invisible unit standing on each node (`Zone.Creatures`, harvest_companion).
  @harvest_companion 6_153

  @doc "The timer's length in seconds: Hazard 103's `meterMaxValue`."
  def seconds do
    case Hazard.entry(@hazard) do
      %{meterMaxValue: max} when is_number(max) and max > 0 -> trunc(max)
      _ -> @default_seconds
    end
  end

  @impl true
  def on_load(_ctx), do: {[], %{left: nil, run: 0}}

  @impl true
  def on_add_to_map(%{type: :player, guid: guid, name: name}, ctx) do
    case timer_state(ctx) do
      %{left: nil} = state ->
        left = seconds()
        run = Map.get(state, :run, 0) + 1
        Logger.info("[WurmTunnel] #{name} arrives in world #{ctx.world_id}: #{left} s")

        {[{:packet, guid, list(left)}, action(guid, ServerHazardAction.enable()), tick(run)],
         state |> Map.put(:left, left) |> Map.put(:run, run)}

      %{left: left} when left > 0 ->
        {[{:packet, guid, list(left)}, action(guid, ServerHazardAction.enable())], timer_state(ctx)}

      _ ->
        :ok
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @doc """
  A player leaves the tunnel (an Escape Rope, a teleport, a logout): the bar goes from their screen
  (an empty ServerHazardList) and the countdown stops, so the next arrival starts it from the full time.
  """
  @impl true
  def on_remove_from_map(%{type: :player, guid: guid, name: name}, ctx) do
    case timer_state(ctx) do
      %{left: left} = state when is_integer(left) ->
        Logger.info("[WurmTunnel] #{name} leaves world #{ctx.world_id}: the timer stops")

        # The empty list alone: the player is often already on their way out (an Escape Rope's
        # teleport), and a ServerHazardAction for a hazard the client no longer lists fails the
        # message ("Invalid or foreign Message Id #265", a community tester).
        {[{:packet, guid, %ServerHazardList{hazards: []}}], state |> Map.put(:left, nil) |> Map.put(:run, Map.get(state, :run, 0) + 1)}

      _ ->
        :ok
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_timer(:tick, run, ctx) do
    case timer_state(ctx) do
      %{left: left} = state when is_integer(left) and left > 0 ->
        if Map.get(state, :run) == run, do: count_down(state, ctx), else: :ok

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
         {:packet, :players, %ServerHazardAction{hazard_id: @hazard, action: ServerHazardAction.updated()}},
         tick(state[:run])
       ], %{state | left: left}}
    else
      Logger.info("[WurmTunnel] Time is up in world #{ctx.world_id}: the nodes left go")

      {[
         {:packet, :players, %ServerHazardList{hazards: []}},
         {:packet, :players, %ServerHazardAction{hazard_id: @hazard, action: ServerHazardAction.remove()}}
       ] ++ despawn_nodes(ctx), %{state | left: 0}}
    end
  end

  defp tick(run), do: {:timer, :tick, 1_000, run}

  # Every node of the tunnel's data, and the companions that stand on them.
  defp despawn_nodes(ctx) do
    nodes = BezgelorWorld.Zone.OreWurms.node_ids(ctx.world_id)

    for id <- [@harvest_companion | nodes], do: {:despawn, {:creature_id, id}}
  end

  defp timer_state(ctx), do: ctx.state || %{left: nil}

  defp action(guid, action), do: {:packet, guid, %ServerHazardAction{hazard_id: @hazard, action: action}}

  defp list(left) do
    %ServerHazardList{
      hazards: [
        ServerHazardList.hazard(hazard_id: @hazard, type: 4, meter: left * 1.0, max: seconds() * 1.0)
      ]
    }
  end
end
