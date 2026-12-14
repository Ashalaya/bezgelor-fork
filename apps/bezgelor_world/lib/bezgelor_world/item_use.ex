defmodule BezgelorWorld.ItemUse do
  @moduledoc """
  Using an item up once its ItemSpecial's cast has executed (`Spell.Caster` action
  `{:item_used, use}`; see `BezgelorWorld.Handler.ItemUseHandler`).

  The item is looked up again by guid, so an item that was deleted or moved away
  while the spell was casting is simply not used up, and one whose cast was
  cancelled or interrupted before it executed (it never gets here) keeps its charge.
  `use` is `%{guid: item guid, character_id: id, zone: {world, instance}, entity_guid: guid}`.
  """

  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  @doc "Use the item up (a charge or one of the stack) and tell the client."
  @spec consume(map(), pid()) :: :ok
  def consume(%{guid: guid, character_id: character_id} = use, connection) do
    model = Inventory.load(character_id)

    with %{} = item <- Inventory.get_item_by_guid(model, guid),
         {:ok, model} <- Inventory.use_item(model, item),
         {:ok, packets} <- Inventory.commit(model) do
      # "You consumed a ..." (Achievement type 80)
      BezgelorWorld.Progress.publish(character_id, {:item_consumed, item.item_id})

      for packet <- packets do
        {:ok, writer} = packet.__struct__.write(packet, PacketWriter.new())
        Connection.send_packet(connection, packet.__struct__.opcode(), PacketWriter.to_binary(writer))
      end

      # CollectItem quest objectives count what is in the bags.
      with {world_id, instance_id} <- use[:zone],
           do: ZoneInstance.items_changed({world_id, instance_id}, use[:entity_guid], :all)

      :ok
    else
      other ->
        Logger.debug("[ItemUse] #{guid} not used up: #{inspect(other)}")
        :ok
    end
  rescue
    error ->
      Logger.warning("[ItemUse] using item #{inspect(guid)} up failed: #{Exception.message(error)}")
      :ok
  end
end
