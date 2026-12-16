defmodule BezgelorProtocol.Packets.World.Who do
  @moduledoc """
  /who: ClientWhoRequest (0x0959) and ServerWhoResponse (0x095A), in the
  client's layouts (`docs/community/protocol/families/social-info.md`).

  Request: `parameter count 32`, that many parameters (`type 4 bits` + data),
  `group count 32`, then that many uint32. The group counts split the
  parameters into groups: the parameters of one group are ANDed, the groups
  are ORed (NexusForever `ClientWhoRequest`). Each count is the index where
  the next group starts; the last group runs to the end.

  | Type | Parameter | Data |
  |---|---|---|
  | 0 | Level | minimum u32, maximum u32 |
  | 1 | Race | race id 14 |
  | 2 | Path | path 3 |
  | 3 | Class | class id 14 |
  | 4 | Zone | world zone id 15 |
  | 5 | Guild | guild name (wide string) |
  | 6 | Player | player name (wide string) |
  | 7 | Combo | search string, race 14, path 3, class 14, zone 15, zone 14 |
  | 8 | Faction | faction id 14 |

  Response: `player count 32`, players (name, realm, level 32, race 5, class 5,
  sex 2, faction 14, path 3, zone 15), `result 2` (0 ok, 1 partial, 2 under
  cooldown).
  """

  alias BezgelorProtocol.{PacketReader, PacketWriter}

  @doc "Parse a ClientWhoRequest payload into `%{parameters: [...], group_counts: [...]}`."
  @spec read(binary()) :: {:ok, map()} | {:error, term()}
  def read(payload) do
    r = PacketReader.new(payload)

    with {:ok, count, r} <- PacketReader.read_uint32(r),
         true <- count <= 64 or {:error, :too_many_parameters},
         {:ok, parameters, r} <- read_n(r, count, &parameter/1),
         {:ok, groups, r} <- PacketReader.read_uint32(r),
         true <- groups <= 64 or {:error, :too_many_groups},
         {:ok, group_counts, _r} <- read_n(r, groups, &PacketReader.read_uint32/1) do
      {:ok, %{parameters: parameters, group_counts: group_counts}}
    end
  end

  defp parameter(r) do
    with {:ok, type, r} <- PacketReader.read_bits(r, 4), do: data(type, r)
  end

  defp data(0, r) do
    with {:ok, min, r} <- PacketReader.read_uint32(r),
         {:ok, max, r} <- PacketReader.read_uint32(r),
         do: {:ok, {:level, min, max}, r}
  end

  defp data(type, r) when type in [1, 3, 8] do
    with {:ok, v, r} <- PacketReader.read_bits(r, 14) do
      {:ok, {%{1 => :race, 3 => :class, 8 => :faction}[type], v}, r}
    end
  end

  defp data(2, r) do
    with {:ok, v, r} <- PacketReader.read_bits(r, 3), do: {:ok, {:path, v}, r}
  end

  defp data(4, r) do
    with {:ok, v, r} <- PacketReader.read_bits(r, 15), do: {:ok, {:zone, v}, r}
  end

  defp data(type, r) when type in [5, 6] do
    with {:ok, v, r} <- PacketReader.read_wide_string(r) do
      {:ok, {%{5 => :guild, 6 => :player}[type], v}, r}
    end
  end

  defp data(7, r) do
    with {:ok, text, r} <- PacketReader.read_wide_string(r),
         {:ok, race, r} <- PacketReader.read_bits(r, 14),
         {:ok, path, r} <- PacketReader.read_bits(r, 3),
         {:ok, class, r} <- PacketReader.read_bits(r, 14),
         {:ok, zone, r} <- PacketReader.read_bits(r, 15),
         {:ok, zone2, r} <- PacketReader.read_bits(r, 14) do
      {:ok, {:combo, %{text: text, race: race, path: path, class: class, zone: zone, zone2: zone2}}, r}
    end
  end

  defp data(type, _r), do: {:error, {:unknown_who_parameter, type}}

  defp read_n(r, count, fun), do: read_n(r, count, fun, [])
  defp read_n(r, 0, _fun, acc), do: {:ok, Enum.reverse(acc), r}

  defp read_n(r, n, fun, acc) do
    with {:ok, v, r} <- fun.(r), do: read_n(r, n - 1, fun, [v | acc])
  end

  defmodule Response do
    @moduledoc "ServerWhoResponse (0x095A); players are maps with name, realm, level, race, class, sex, faction, path, zone."
    @behaviour BezgelorProtocol.Packet.Writable
    defstruct players: [], result: 0

    @impl true
    def opcode, do: :server_who_response

    @impl true
    def write(p, w) do
      w = PacketWriter.write_uint32(w, length(p.players))

      w =
        Enum.reduce(p.players, w, fn pl, w ->
          w
          |> PacketWriter.write_character_name(pl.name)
          |> PacketWriter.write_wide_string(Map.get(pl, :realm, ""))
          |> PacketWriter.write_uint32(pl.level)
          |> PacketWriter.write_bits(pl.race, 5)
          |> PacketWriter.write_bits(pl.class, 5)
          |> PacketWriter.write_bits(pl.sex, 2)
          |> PacketWriter.write_bits(pl.faction, 14)
          |> PacketWriter.write_bits(pl.path, 3)
          |> PacketWriter.write_bits(pl.zone, 15)
        end)

      {:ok, PacketWriter.write_bits(w, p.result, 2)}
    end
  end
end
