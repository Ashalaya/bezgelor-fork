defmodule BezgelorWorld.RapidTransport do
  @moduledoc """
  The price of a Rapid Transport to a TaxiNode, in copper, as the client works it out for the
  taxi map's `monCostRapidTransport` (WildStar64.exe 0x1404af1e0, called by 0x1404adc50 from the
  map's destination list 0x140706140):

    * base = the node's `contentTier` x GameFormula 1310 `datafloat0` x GameFormula 952
      `datafloat0` (tier 1: 40 x 132.75 = 5,310);
    * to a node in the player's world: base + the distance (metres) from the player to the
      node's WorldLocation2;
    * to another world: base + `contentTier` x GameFormula 1310 `datafloat01` (2,500 a tier);
    * truncated to whole copper.

  The client shows another price, in another currency, when the player holds a certain spell
  state (0x1404af440); that case is not modelled here, the Rapid Transport spell's cooldown keeps
  the player from travelling then anyway.

  The trip and its fare are made together by the player's connection (`ride/2`): no fare, no trip;
  no trip, the fare goes back. The zone only works out the price.
  """

  alias BezgelorData.Store
  alias BezgelorProtocol.{PacketWriter, Teleport}
  alias BezgelorProtocol.Packets.World.ServerCombatReward
  alias BezgelorWorld.EconomyEvents

  require Logger

  # CurrencyType 1: credits.
  @credits 1

  @formula_rates 1310
  @formula_scale 952

  @doc "The fare to TaxiNode `node_id` from `position` in world `world_id`, or `:error`."
  @spec price(non_neg_integer(), non_neg_integer() | nil, {number(), number(), number()}) ::
          {:ok, non_neg_integer()} | :error
  def price(node_id, world_id, {x, y, z}) do
    with {:ok, node} <- Store.get_taxi_node(node_id),
         {:ok, location} <- Store.get_world_location(node.worldLocation2Id),
         {:ok, rates} <- Store.get_game_formula(@formula_rates),
         {:ok, scale} <- Store.get_game_formula(@formula_scale) do
      tier = Map.get(node, :contentTier, 0) || 0
      base = tier * rates.datafloat0 * scale.datafloat0

      fare =
        if location.worldId == world_id do
          dx = x - location.position0
          dy = y - location.position1
          dz = z - location.position2
          base + :math.sqrt(dx * dx + dy * dy + dz * dz)
        else
          base + tier * rates.datafloat01
        end

      {:ok, trunc(fare)}
    else
      _ -> :error
    end
  end

  @doc """
  In the player's connection: take the fare `location` carries (`%{character_id, copper}`), then
  teleport. Answers as `BezgelorProtocol.Teleport.teleport_to/2` does, the new credit totals among
  the packets. A player who no longer has the fare pays what they have (the handler refused the
  request when they could not pay it). A fare that cannot be written means no trip
  (`{:error, {:fare_not_taken, reason}, [], state}`); a trip refused or failed after it gives the
  fare back.
  """
  @spec ride(map(), map()) :: {:ok, list(), map()} | {:error, term(), list(), map()}
  def ride(%{session_data: %{character_id: id}} = state, %{fare: %{character_id: id, copper: price}} = location) do
    case charge(id, price) do
      {:ok, paid, taken} ->
        if paid < price, do: Logger.warning("[RapidTransport] #{id} paid #{paid} of #{price} copper")
        travel(state, location, id, paid, taken)

      {:error, reason} ->
        Logger.warning("[RapidTransport] #{id} stays: the fare of #{price} copper not taken: #{inspect(reason)}")
        {:error, {:fare_not_taken, reason}, [], state}
    end
  end

  # Another character's fare, or none in the world: no trip.
  def ride(state, _location), do: {:error, :not_in_world, [], state}

  defp travel(state, location, id, paid, taken) do
    case Teleport.teleport_to(state, location) do
      {:ok, packets, state} ->
        Logger.info("[RapidTransport] #{id} travelled for #{paid} copper")
        {:ok, taken ++ packets, state}

      {:error, reason, packets, state} ->
        {:error, reason, taken ++ give_back(id, paid) ++ packets, state}
    end
  rescue
    error ->
      give_back(id, paid)
      reraise error, __STACKTRACE__
  end

  defp charge(id, price) do
    paid = min(price, Map.get(BezgelorDb.Inventory.money(id), @credits, 0))

    with {:ok, packets} <- move_credits(id, -paid),
         do: {:ok, paid, packets}
  rescue
    error -> {:error, Exception.message(error)}
  end

  defp give_back(id, paid) do
    case move_credits(id, paid) do
      {:ok, packets} ->
        packets

      {:error, reason} ->
        Logger.error("[RapidTransport] fare of #{paid} copper not given back to character #{id}: #{inspect(reason)}")
        []
    end
  end

  defp move_credits(_id, 0), do: {:ok, []}

  defp move_credits(id, delta) do
    case BezgelorDb.Inventory.modify_currency(id, :gold, delta) do
      {:ok, currency} ->
        EconomyEvents.currency(id, @credits, delta, currency.gold, :rapid_transport)
        {:ok, [encode(ServerCombatReward.currency(@credits, currency.gold))]}

      {:error, reason} ->
        {:error, reason}
    end
  rescue
    error -> {:error, Exception.message(error)}
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    {module.opcode(), PacketWriter.to_binary(writer)}
  end
end
