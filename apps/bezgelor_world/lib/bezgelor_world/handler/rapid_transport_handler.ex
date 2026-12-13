defmodule BezgelorWorld.Handler.RapidTransportHandler do
  @moduledoc """
  ClientRapidTransport (NexusForever `ClientRapidTransportHandler`): the player
  confirmed a Rapid Transport destination on the taxi map.

  Checks the TaxiNode exists, the player's level reaches its AutoUnlockLevel and
  its WorldLocation2 exists, then casts the Rapid Transport spell
  (GameFormula 1307 dataint0, Spell4 82922 "Rapid Transport - Global - Tier 1":
  5 s cast, 1 h cooldown) with the node as the cast's TaxiNode parameter. The
  spell's RapidTransport effect (`BezgelorWorld.Spell.Caster`) teleports the
  player to the node's WorldLocation2.

  The fare (`BezgelorWorld.RapidTransport.price/3`, the client's own formula) must be in the
  player's purse when they ask, or the answer is GenericError VendorNotEnoughCash; it is paid
  as the trip is made, after the spell's RapidTransport effect goes (`RapidTransport.ride/2`).
  NexusForever charged nothing (production report 762: "Quick travel doesn't actually consume
  any currency"). The client's "unlocked" state isn't checked, as in NexusForever. Invalid
  requests (NexusForever: InvalidPacketValueException) are logged and dropped.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorData.Store
  alias BezgelorDb.Characters
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ClientRapidTransport, ServerGenericError}
  alias BezgelorWorld.RapidTransport
  alias BezgelorWorld.Zone.Instance

  require Logger

  @game_formula_rapid_transport 1307

  @impl true
  def handle(payload, state) do
    with {:ok, packet, _} <- ClientRapidTransport.read(PacketReader.new(payload)),
         {:ok, node} <- Store.get_taxi_node(packet.taxi_node),
         :ok <- check_level(node, state),
         {:ok, _location} <- Store.get_world_location(node.worldLocation2Id),
         {:ok, %{dataint0: spell4_id}} <- Store.get_game_formula(@game_formula_rapid_transport),
         world_id when not is_nil(world_id) <- state.session_data[:world_id],
         guid when not is_nil(guid) <- state.session_data[:entity_guid],
         zone = {world_id, state.session_data[:instance_id] || 1},
         :ok <- check_fare(zone, guid, packet.taxi_node, state) do
      Instance.cast_spell(zone, guid, %{spell4_id: spell4_id, taxi_node: packet.taxi_node})

      {:ok, state}
    else
      {:refuse, price, have} ->
        Logger.info("[RapidTransport] refused: the fare is #{price} copper, the purse #{have}")
        error = %ServerGenericError{error: ServerGenericError.vendor_not_enough_cash()}
        {:ok, writer} = ServerGenericError.write(error, PacketWriter.new())
        payload = PacketWriter.to_binary(writer)
        {:reply_world_encrypted, ServerGenericError.opcode(), payload, state}

      other ->
        Logger.warning("ClientRapidTransport rejected: #{inspect(other)}")
        {:ok, state}
    end
  end

  # The fare from where the player stands now against their credits (currency 1).
  defp check_fare(zone, guid, node_id, state) do
    with %{^guid => %{position: position}} <- Instance.trade_probe(zone, [guid]),
         {:ok, price} <- RapidTransport.price(node_id, elem(zone, 0), position),
         character_id when is_integer(character_id) <- state.session_data[:character_id] do
      have = Map.get(BezgelorDb.Inventory.money(character_id), 1, 0)
      if have >= price, do: :ok, else: {:refuse, price, have}
    else
      _ -> :ok
    end
  catch
    :exit, _reason -> :ok
  end

  defp check_level(%{autoUnlockLevel: unlock}, state) do
    if player_level(state) >= unlock, do: :ok, else: {:error, {:level_below, unlock}}
  end

  # The level as stored now (it changes in play; the session's character is
  # from world entry).
  defp player_level(state) do
    with account_id when is_integer(account_id) <- state.session_data[:account_id],
         character_id when is_integer(character_id) <- state.session_data[:character_id],
         %{level: level} <- Characters.get_character(account_id, character_id) do
      level
    else
      _ -> get_in(state.session_data, [:character, Access.key(:level)]) || 1
    end
  end
end
