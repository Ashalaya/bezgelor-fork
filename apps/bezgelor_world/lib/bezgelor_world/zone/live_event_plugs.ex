defmodule BezgelorWorld.Zone.LiveEventPlugs do
  @moduledoc """
  Which player of an open world has the live events' plugs (`BezgelorWorld.LiveEvents.Plugs`): the
  zone keeps, per player, the rows its client was sent (`player_info[:live_plugs]`) and sends only
  what changes.

  - `entered/2`: a player came in. Its map entry sent the plugs already (`character[:live_plugs]`);
    an event that began or ended while it was loading is made up for here.
  - `sync/1`: an event began or ended (`:live_events_changed`), and once a second, which is when a
    player who comes near on foot, on a mount or by taxi gets them.

  Who stands where a plug puts something solid is taken to the nearest free place first
  (`BezgelorWorld.LiveEvents.SafeSpots`).
  """

  require Logger

  alias BezgelorProtocol.Connection
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.LiveEvents.{Plugs, SafeSpots}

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
      state
    else
      make_way(state, info, guid, wanted -- held)

      for {opcode, payload} <- Plugs.change(held, wanted),
          do: Connection.send_packet(info.connection, opcode, payload)

      hold(state, guid, wanted)
    end
  end

  # Before the plugs `coming` are sent, so the player is off the place when it fills.
  defp make_way(state, %{connection: connection}, guid, coming) do
    with %{^guid => %{position: position, rotation: rotation}} <- state.entities,
         {_, _, _} = spot <- SafeSpots.find(coming, position) do
      Logger.info(
        "[LiveEvent] #{guid} moved from #{inspect(position)}: a plug's props come there"
      )

      send(
        connection,
        {:teleport_to, %{world_id: state.zone_id, position: spot, rotation: rotation}}
      )
    end

    :ok
  end

  defp hold(state, guid, rows),
    do: put_in(state, [Access.key!(:player_info), guid, :live_plugs], rows)
end
