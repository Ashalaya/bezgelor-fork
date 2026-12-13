defmodule BezgelorProtocol.ClientOracle.ForceKickPacketsTest do
  @moduledoc "ServerForceKick (0x036A) against the client's own unpack function (0x14007e950)."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.ServerForceKick

  test "the reasons the server sends are read whole into the client's struct" do
    for name <- [:logged_out_by_gm, :account_disconnected] do
      reason = ServerForceKick.reason(name)
      payload = ClientOracle.encode(ServerForceKick, %ServerForceKick{reason: reason})

      assert payload == <<reason>>

      assert {:ok, %{consumed_bits: 5, struct: struct}} =
               ClientOracle.unpack(:server_force_kick, payload)

      assert <<^reason::little-32, _::binary>> = Base.decode16!(struct, case: :mixed)
      assert :ok = ClientOracle.accepts?(:server_force_kick, payload)
    end
  end
end
