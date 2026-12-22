defmodule BezgelorWorld.Zone.LiveEventPlugs do
  @moduledoc """
  Which player of an open world has the live events' plugs (`BezgelorWorld.LiveEvents.Plugs`): the
  zone keeps, per player, the rows its client was sent (`player_info[:live_plugs]`) and sends only
  what changes.

  - `entered/2`: a player came in. Its map entry sent the plugs already (`character[:live_plugs]`);
    an event that began or ended while it was loading is made up for here.
  - `sync/1`: an event began or ended (`:live_events_changed`), and once a second, which is when a
    player who comes near on foot, on a mount or by taxi gets them.

  Who stands on a place the plug fills or walls in as it comes is taken to the nearest free place first
  (`BezgelorWorld.LiveEvents.SafeSpots`); one who is dead then, once it lives again there. Who stands on a plug's
  own ground when it goes stays where it is and falls, which costs no health.
  """

  require Logger

  alias BezgelorProtocol.Connection
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.LiveEvents.{Plugs, SafeSpots}
  alias BezgelorWorld.Zone.FallDamage

  # A move that was refused (another teleport was on its way) is asked for again after this.
  @again_ms 3_000

  @doc "Player `guid` came into the zone."
  @spec entered(map(), non_neg_integer()) :: map()
  def entered(%{instance_id: 1} = state, guid) do
    held = Map.get(state.player_info[guid].character, :live_plugs) || []
    state = hold(state, guid, held)
    settle(state, guid, LiveEvents.plugs(state.zone_id))
  end

  def entered(state, _guid), do: state

  @doc "Every player of the zone as the events want it now."
  @spec sync(map()) :: map()
  def sync(%{instance_id: 1} = state) do
    rows = LiveEvents.plugs(state.zone_id)
    Enum.reduce(Map.keys(state.player_info), state, &settle(&2, &1, rows))
  end

  def sync(state), do: state

  defp settle(state, guid, rows) do
    info = state.player_info[guid]
    held = Map.get(info, :live_plugs, [])

    wanted =
      case state.entities do
        %{^guid => %{position: position}} -> Plugs.wanted(rows, held, position)
        _ -> held
      end

    if wanted == held do
      make_way(state, guid, held)
    else
      # Off the place before it fills.
      state = state |> stands_in_the_way(guid, wanted -- held) |> make_way(guid, wanted)

      for {opcode, payload} <- Plugs.change(held, wanted),
          do: Connection.send_packet(info.connection, opcode, payload)

      state |> ground_goes(guid, held -- wanted) |> hold(guid, wanted)
    end
  end

  # A plug's own ground (flag 1) goes with it, from under who stands in its rectangle: up to 19 m of fall that no
  # player chose. It costs nothing (`BezgelorWorld.Zone.FallDamage`). Anywhere else a fall is the player's own.
  defp ground_goes(state, guid, going) do
    with %{^guid => %{position: position}} <- state.entities,
         true <- Enum.any?(going, &(rem(&1.flags, 2) == 1 and Plugs.on?(&1, position))) do
      FallDamage.exempt(state, guid)
    else
      _ -> state
    end
  end

  # Looked at once, as the plugs `coming` come: who is on one of their places then has a move due
  # (`info[:off_the_plug]`: when it was last asked for).
  defp stands_in_the_way(state, guid, coming) do
    if spot(state, guid, coming), do: due(state, guid, nil), else: state
  end

  # The move, while the player still stands there. The dead and the riders of a taxi cannot be teleported
  # (`BezgelorProtocol.Teleport`): they are looked at again each second until they can, or are elsewhere.
  defp make_way(state, guid, rows) do
    info = state.player_info[guid]

    with %{off_the_plug: asked_at} <- info,
         {_, _, _} = spot <- spot(state, guid, rows) do
      if free?(state, guid, info) and (asked_at == nil or now() - asked_at >= @again_ms),
        do: move(state, guid, info, spot),
        else: state
    else
      nil ->
        %{state | player_info: Map.put(state.player_info, guid, Map.delete(info, :off_the_plug))}

      _nothing_due ->
        state
    end
  end

  # The full world change, also for the living: the way every login and every arrival from another map takes. The
  # in-place move (`BezgelorProtocol.Teleport.in_world?/2`) crashed the real client right after a wake
  # (`BezgelorWorld.Zone.DeathHooks`), and this one can go out right after a wake or a loading screen.
  defp move(state, guid, info, spot) do
    entity = state.entities[guid]

    Logger.info(
      "[LiveEvent] #{guid} moved off #{inspect(entity.position)}: a plug takes that place up"
    )

    location = %{
      world_id: state.zone_id,
      position: spot,
      rotation: entity.rotation,
      world_change: true
    }

    send(info.connection, {:teleport_to, location})
    due(state, guid, now())
  end

  defp spot(state, guid, rows) do
    case state.entities do
      %{^guid => %{position: position}} -> SafeSpots.find(rows, position)
      _ -> nil
    end
  end

  defp free?(state, guid, info),
    do: info[:ghost] == nil and info[:taxi] == nil and state.entities[guid].health != 0

  defp due(state, guid, at),
    do: put_in(state, [Access.key!(:player_info), guid, :off_the_plug], at)

  defp now, do: System.monotonic_time(:millisecond)

  defp hold(state, guid, rows),
    do: put_in(state, [Access.key!(:player_info), guid, :live_plugs], rows)
end
