defmodule BezgelorProtocol.Packets.World.Chat.ServerPackets do
  @moduledoc """
  The server's chat channel messages. Layouts are the client's own
  (`docs/community/protocol/families/chat.md`, every one checked by the client
  oracle in `test/client_oracle/social_packets_test.exs`); where NexusForever
  differs (`ServerChatFlag`, `ServerChatList`) the client wins.

  | Opcode | Message | Fields |
  |---|---|---|
  | 0x01BB | ServerChatJoinResult | channel type 14, name, result 5 |
  | 0x01BC | ServerChatJoin | channel type 14, chat id 64, name, member count 32, flags 32, order 32 |
  | 0x01BF | ServerChatLeave | channel type 14, chat id 64, reason 2 (0 left, 1 kicked, 2 banned) |
  | 0x01C0 | ServerChatList | channel type 14, chat id 64, count 32, names, flags (u32 each), more 1 |
  | 0x01B5 | ServerChatAction | channel type 14, chat id 64, actor, acted on, action 4 |
  | 0x01B7 | ServerChatFlag | channel type 14, chat id 64, flags 32 |
  | 0x01D3 | ServerChatResult | channel type 14, chat id 64, result 5, chat message id 16 |
  | 0x01D9 | ServerChatWhisperFail | recipient name, account whisper 1, chat message id 16 |
  | 0x01DA | ServerChatZoneChange | world zone id 15 |

  What the client does with them (decompiled handlers): `ServerChatJoin`
  creates a channel the client doesn't know, but only for server-side channel
  types (ChatChannel.tbl flag 0x80: Zone, Trade, Nexus, Custom...); for the
  zone-named types (flag 0x400) the name comes from `ServerChatZoneChange`.
  `ServerChatLeave` removes it again (kicked and banned have their own
  messages). Lines for a server-side channel must carry the channel's chat id.
  """

  alias BezgelorProtocol.PacketWriter

  defmodule JoinResult do
    @moduledoc false
    @behaviour BezgelorProtocol.Packet.Writable
    defstruct channel_id: 0, name: "", result: 0

    @impl true
    def opcode, do: :server_chat_join_result

    @impl true
    def write(p, w) do
      {:ok,
       w
       |> PacketWriter.write_bits(p.channel_id, 14)
       |> PacketWriter.write_wide_string(p.name)
       |> PacketWriter.write_bits(p.result, 5)}
    end
  end

  defmodule Join do
    @moduledoc false
    @behaviour BezgelorProtocol.Packet.Writable
    defstruct channel_id: 0, chat_id: 0, name: "", member_count: 0, flags: 0, order: 0

    @impl true
    def opcode, do: :server_chat_join

    @impl true
    def write(p, w) do
      {:ok,
       w
       |> PacketWriter.write_bits(p.channel_id, 14)
       |> PacketWriter.write_uint64(p.chat_id)
       |> PacketWriter.write_wide_string(p.name)
       |> PacketWriter.write_uint32(p.member_count)
       |> PacketWriter.write_uint32(p.flags)
       |> PacketWriter.write_uint32(p.order)}
    end
  end

  defmodule Leave do
    @moduledoc false
    @behaviour BezgelorProtocol.Packet.Writable
    defstruct channel_id: 0, chat_id: 0, reason: 0

    @impl true
    def opcode, do: :server_chat_leave

    @impl true
    def write(p, w) do
      {:ok,
       w
       |> PacketWriter.write_bits(p.channel_id, 14)
       |> PacketWriter.write_uint64(p.chat_id)
       |> PacketWriter.write_bits(p.reason, 2)}
    end
  end

  defmodule MemberList do
    @moduledoc false
    @behaviour BezgelorProtocol.Packet.Writable
    # members: [{name, flags}]
    defstruct channel_id: 0, chat_id: 0, members: [], more: false

    @impl true
    def opcode, do: :server_chat_list

    @impl true
    def write(p, w) do
      w =
        w
        |> PacketWriter.write_bits(p.channel_id, 14)
        |> PacketWriter.write_uint64(p.chat_id)
        |> PacketWriter.write_uint32(length(p.members))

      w = Enum.reduce(p.members, w, fn {name, _}, w -> PacketWriter.write_character_name(w, name) end)
      w = Enum.reduce(p.members, w, fn {_, flags}, w -> PacketWriter.write_uint32(w, flags) end)
      {:ok, PacketWriter.write_bits(w, if(p.more, do: 1, else: 0), 1)}
    end
  end

  defmodule Action do
    @moduledoc false
    @behaviour BezgelorProtocol.Packet.Writable
    defstruct channel_id: 0, chat_id: 0, actor: "", acted_on: "", action: 0

    @impl true
    def opcode, do: :server_chat_action

    @impl true
    def write(p, w) do
      {:ok,
       w
       |> PacketWriter.write_bits(p.channel_id, 14)
       |> PacketWriter.write_uint64(p.chat_id)
       |> PacketWriter.write_character_name(p.actor)
       |> PacketWriter.write_character_name(p.acted_on)
       |> PacketWriter.write_bits(p.action, 4)}
    end
  end

  defmodule Flag do
    @moduledoc false
    @behaviour BezgelorProtocol.Packet.Writable
    defstruct channel_id: 0, chat_id: 0, flags: 0

    @impl true
    def opcode, do: :server_chat_flag

    @impl true
    def write(p, w) do
      {:ok,
       w
       |> PacketWriter.write_bits(p.channel_id, 14)
       |> PacketWriter.write_uint64(p.chat_id)
       |> PacketWriter.write_uint32(p.flags)}
    end
  end

  defmodule Result do
    @moduledoc false
    @behaviour BezgelorProtocol.Packet.Writable
    defstruct channel_id: 0, chat_id: 0, result: 0, chat_message_id: 0

    @impl true
    def opcode, do: :server_chat_result

    @impl true
    def write(p, w) do
      {:ok,
       w
       |> PacketWriter.write_bits(p.channel_id, 14)
       |> PacketWriter.write_uint64(p.chat_id)
       |> PacketWriter.write_bits(p.result, 5)
       |> PacketWriter.write_uint16(p.chat_message_id)}
    end
  end

  defmodule WhisperFail do
    @moduledoc false
    @behaviour BezgelorProtocol.Packet.Writable
    defstruct recipient: "", account_whisper: false, chat_message_id: 0

    @impl true
    def opcode, do: :server_chat_whisper_fail

    @impl true
    def write(p, w) do
      {:ok,
       w
       |> PacketWriter.write_character_name(p.recipient)
       |> PacketWriter.write_bits(if(p.account_whisper, do: 1, else: 0), 1)
       |> PacketWriter.write_uint16(p.chat_message_id)}
    end
  end

  defmodule ZoneChange do
    @moduledoc false
    @behaviour BezgelorProtocol.Packet.Writable
    defstruct world_zone_id: 0

    @impl true
    def opcode, do: :server_chat_zone_change

    @impl true
    def write(p, w), do: {:ok, PacketWriter.write_bits(w, p.world_zone_id, 15)}
  end
end
