defmodule BezgelorProtocol.Packets.World.ClientPlayerInfoRequest do
  @moduledoc """
  ClientPlayerInfoRequest (0x0597): the client asks who a character identity is
  (names in mail, loot rolls, the bank log, ... only carry an identity).

  Layout: `Type 4 bits (PlayerInfoRequestType), Identity (realm 14 bits + uint64)`.
  Types: 0 Default, 1 Social, 2 Friend, 3 Rival, 4 Neighbour, 5 Loot, 8 BankLog,
  9 Maker, 10 Pvp. The server answers Default, Social, Loot, BankLog, Maker and
  Pvp with `ServerPlayerInfoBasicResponse`.
  """
  @behaviour BezgelorProtocol.Packet.Readable

  alias BezgelorProtocol.PacketReader

  defstruct type: 0, realm_id: 0, id: 0

  @basic_types [0, 1, 5, 8, 9, 10]

  @doc "Request types answered with the basic response."
  def basic_types, do: @basic_types

  @impl true
  def opcode, do: :client_player_info_request

  @impl true
  def read(reader) do
    with {:ok, type, reader} <- PacketReader.read_bits(reader, 4),
         {:ok, realm, reader} <- PacketReader.read_bits(reader, 14),
         {:ok, id, reader} <- PacketReader.read_uint64(reader) do
      {:ok, %__MODULE__{type: type, realm_id: realm, id: id}, reader}
    end
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPlayerInfoBasicResponse do
  @moduledoc """
  ServerPlayerInfoBasicResponse (0x0598): who a character identity is.

  Layout (NexusForever `PlayerInfoBase`, client-verified):
  `ResultCode 3 bits (0 ok, 1 not found, 5 character deleted), Identity (realm
  14 bits + uint64), Name (u16 length in characters including the null, then
  UTF-16 with a null), Faction 14 bits`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct result_code: 0, realm_id: 0, id: 0, name: "", faction: 0

  @impl true
  def opcode, do: :server_player_info_basic_response

  @impl true
  def write(%__MODULE__{} = p, writer) do
    # A bot's name with its label, as PacketWriter.write_character_name/2 does
    name = BezgelorDb.BotNames.shown(p.name)
    utf16 = :unicode.characters_to_binary(name <> <<0>>, :utf8, {:utf16, :little})

    {:ok,
     writer
     |> PacketWriter.write_bits(p.result_code, 3)
     |> PacketWriter.write_bits(p.realm_id, 14)
     |> PacketWriter.write_uint64(p.id)
     |> PacketWriter.write_bits(div(byte_size(utf16), 2), 16)
     |> PacketWriter.write_bytes(utf16)
     |> PacketWriter.write_bits(p.faction, 14)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPlayerInfoFullResponse do
  @moduledoc """
  ServerPlayerInfoFullResponse (0x0599): the answer to a friend, rival or
  neighbour request. The basic response, then `class and path set 1 bit`,
  `path 3`, `class 14`, `level 32`, `last online set 1 bit` and the days since
  the character was last online (float; the FriendsList addon reads "no
  last-online time" as online, so `last_online_days` is nil for an online
  character).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerPlayerInfoBasicResponse

  defstruct result_code: 0,
            realm_id: 0,
            id: 0,
            name: "",
            faction: 0,
            path: 0,
            class: 0,
            level: 1,
            last_online_days: nil

  @impl true
  def opcode, do: :server_player_info_full_response

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok, writer} =
      ServerPlayerInfoBasicResponse.write(
        %ServerPlayerInfoBasicResponse{
          result_code: p.result_code,
          realm_id: p.realm_id,
          id: p.id,
          name: p.name,
          faction: p.faction
        },
        writer
      )

    {:ok,
     writer
     |> PacketWriter.write_bits(if(p.result_code == 0, do: 1, else: 0), 1)
     |> PacketWriter.write_bits(p.path, 3)
     |> PacketWriter.write_bits(p.class, 14)
     |> PacketWriter.write_uint32(p.level)
     |> PacketWriter.write_bits(if(p.last_online_days == nil, do: 0, else: 1), 1)
     |> PacketWriter.write_last_online_days(p.last_online_days || 0.0)}
  end
end
