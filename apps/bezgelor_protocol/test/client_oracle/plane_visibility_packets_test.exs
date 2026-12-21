defmodule BezgelorProtocol.ClientOracle.PlaneVisibilityPacketsTest do
  @moduledoc "ServerPlaneVisibility (0x0172) against the client's own unpack function (0x14008e670)."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.ServerPlaneVisibility

  test "two 8-bit masks, read whole by the client" do
    payload =
      ClientOracle.encode(ServerPlaneVisibility, %ServerPlaneVisibility{
        seen_in: 4,
        planes_seen: 5
      })

    assert payload == <<4, 5>>

    assert {:ok, %{consumed_bits: 16}} =
             ClientOracle.unpack(:server_plane_visibility_spell_slinger_void, payload)

    assert :ok = ClientOracle.accepts?(:server_plane_visibility_spell_slinger_void, payload)
    assert {:error, _} = ClientOracle.accepts?(:server_plane_visibility_spell_slinger_void, <<4>>)
  end
end
