defmodule BezgelorProtocol.ClientOracle.CharacterListPacketsTest do
  @moduledoc """
  The character list against the client's parser. Its appearance label count is 4 bits, so at most
  15 label and value pairs can be sent for one character: a longer look stalled the client at
  "retrieving characters" (test world, 2026-12-08).
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  import ExUnit.CaptureLog

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.ServerCharacterList
  alias BezgelorProtocol.Packets.World.ServerCharacterList.CharacterEntry

  defp entry(id, pairs) do
    %CharacterEntry{
      id: id,
      name: "Lookcheck #{id}",
      race: 1,
      class: 1,
      faction: 167,
      level: 3,
      path: 0,
      labels: Enum.to_list(1..pairs),
      values: Enum.to_list(1..pairs),
      bones: List.duplicate(0.0, 48)
    }
  end

  defp list(characters), do: %ServerCharacterList{characters: characters, realm_id: 1, server_time: 1}

  test "a look of 15 pairs is accepted" do
    payload = ClientOracle.encode(ServerCharacterList, list([entry(1, 15), entry(2, 8)]))
    assert :ok = ClientOracle.accepts?(:server_character_list, payload)
  end

  test "a look of 17 pairs is sent as its first 15, and the client accepts the list" do
    {payload, log} =
      with_log(fn -> ClientOracle.encode(ServerCharacterList, list([entry(19, 17), entry(2, 8)])) end)

    assert :ok = ClientOracle.accepts?(:server_character_list, payload)
    assert log =~ "character 19"
    assert log =~ "17"

    assert payload == ClientOracle.encode(ServerCharacterList, list([entry(19, 15), entry(2, 8)]))
  end
end
