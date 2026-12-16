defmodule BezgelorProtocol.Packets.World.Chat.ServerChat do
  @moduledoc """
  ServerChat (0x01C8), NexusForever layout: a chat line shown to the player.

    * Channel: `channel_type` 14 bits (ChatChannelType), `chat_id` uint64
    * `gm`, `self`, `auto_response` 1 bit each
    * From identity: `from_realm_id` 14 bits, `from_id` uint64
    * `from_name`, `from_realm` wide strings
    * `presence_state` 3 bits
    * `text` wide string
    * format count 5 bits, then the `formats` (`Chat.Formats`)
    * `cross_faction` 1 bit
    * `chat_message_id` 16 bits (always 0)
    * `unit_id` 32 bits
    * `premium_tier` 8 bits

  `system/1` builds a System-channel message (NexusForever
  `GlobalChatManager.SendMessage`, what command replies use).

  (An earlier `BezgelorProtocol.Packets.World.ServerChat` with an invented layout
  was removed in the F1 cleanup.)
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Chat.Formats

  # ChatChannelType.System
  @channel_system 2

  defstruct channel_type: @channel_system,
            chat_id: 0,
            gm: false,
            self: false,
            auto_response: false,
            from_realm_id: 0,
            from_id: 0,
            from_name: "",
            from_realm: "",
            presence_state: 0,
            text: "",
            formats: [],
            cross_faction: false,
            chat_message_id: 0,
            unit_id: 0,
            premium_tier: 0

  @impl true
  def opcode, do: :server_chat

  @doc "A System-channel message, as NexusForever command replies."
  def system(text), do: %__MODULE__{channel_type: @channel_system, text: text}

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.channel_type, 14)
     |> PacketWriter.write_bits(p.chat_id, 64)
     |> bit(p.gm)
     |> bit(p.self)
     |> bit(p.auto_response)
     |> PacketWriter.write_bits(p.from_realm_id, 14)
     |> PacketWriter.write_bits(p.from_id, 64)
     |> PacketWriter.write_character_name(p.from_name)
     |> PacketWriter.write_wide_string(p.from_realm)
     |> PacketWriter.write_bits(p.presence_state, 3)
     |> PacketWriter.write_wide_string(p.text)
     |> PacketWriter.write_bits(length(p.formats), 5)
     |> Formats.write_list(p.formats)
     |> bit(p.cross_faction)
     |> PacketWriter.write_bits(p.chat_message_id, 16)
     |> PacketWriter.write_bits(p.unit_id, 32)
     |> PacketWriter.write_bits(p.premium_tier, 8)}
  end

  defp bit(writer, true), do: PacketWriter.write_bits(writer, 1, 1)
  defp bit(writer, _), do: PacketWriter.write_bits(writer, 0, 1)
end
