defmodule BezgelorProtocol.ClientOracle.SpellMissedPacketsTest do
  @moduledoc "ServerSpellMissed (0x07FB) against the client's own unpack function (0x1400956e0)."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.ServerSpellMissed

  defp miss(n), do: %{unit_id: 0x4000_0000 + n, reason: 0, time_ms: 0}

  test "a cast id and its missed targets, read whole by the client" do
    for misses <- [[], [miss(1)], [miss(1), miss(2), %{miss(3) | reason: 15, time_ms: 250}]] do
      payload =
        ClientOracle.encode(ServerSpellMissed, %ServerSpellMissed{
          server_unique_id: 42,
          misses: misses
        })

      assert {:ok, %{consumed_bits: bits}} = ClientOracle.unpack(:server_spell_remove, payload)
      assert bits == 64 + 68 * length(misses)
      assert :ok = ClientOracle.accepts?(:server_spell_remove, payload)

      assert {:error, _} =
               ClientOracle.accepts?(
                 :server_spell_remove,
                 binary_part(payload, 0, byte_size(payload) - 1)
               )
    end
  end

  test "the client's struct holds the cast id first and the count after it" do
    payload =
      ClientOracle.encode(ServerSpellMissed, %ServerSpellMissed{
        server_unique_id: 0x1234_5678,
        misses: [miss(1), miss(2)]
      })

    assert {:ok, %{struct: struct}} = ClientOracle.unpack(:server_spell_remove, payload)

    assert <<0x1234_5678::little-32, 2::little-32, _::binary>> =
             Base.decode16!(struct, case: :mixed)
  end
end
