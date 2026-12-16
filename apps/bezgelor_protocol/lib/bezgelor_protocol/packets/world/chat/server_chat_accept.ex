defmodule BezgelorProtocol.Packets.World.Chat.ServerChatAccept do
  @moduledoc """
  ServerChatAccept (0x01C2), NexusForever layout: the server accepted a
  ClientChat line (NexusForever sends it for every command before running it).

    * `chat_message_id` uint16 (the ClientChat's)
    * `gm` 1 bit
    * format count 5 bits, then that many ItemFull records (the client swaps
      the ItemGuid links of the line it sent for these, `Chat.Formats.item_full/1`)
    * `sender_name`, `realm_name` wide strings
    * `unit_id` uint32
    * `premium_tier` 8 bits
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Chat.Formats

  defstruct chat_message_id: 0,
            gm: false,
            item_formats: [],
            sender_name: "",
            realm_name: "",
            unit_id: 0,
            premium_tier: 1

  @impl true
  def opcode, do: :server_chat_accept

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.chat_message_id, 16)
     |> PacketWriter.write_bits(if(p.gm, do: 1, else: 0), 1)
     |> PacketWriter.write_bits(length(p.item_formats), 5)
     |> write_item_formats(p.item_formats)
     |> PacketWriter.write_character_name(p.sender_name)
     |> PacketWriter.write_wide_string(p.realm_name)
     |> PacketWriter.write_bits(p.unit_id, 32)
     |> PacketWriter.write_bits(p.premium_tier, 8)}
  end

  # Struct_140085790 is the ItemFull model without the type/start/stop header.
  defp write_item_formats(writer, models) do
    Enum.reduce(models, writer, fn {:item_full, _} = model, w -> Formats.write_model(w, model) end)
  end
end
