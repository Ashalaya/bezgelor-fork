defmodule BezgelorProtocol.Packets.World.ServerPlaneVisibility do
  @moduledoc """
  Server message 0x0172 (NexusForever's ServerPlaneVisibilitySpellSlingerVoid): the planes the
  player is seen in and the planes it sees, as bit masks (1 the world, 4 the Void).

  Two 8-bit fields (WildStar64 unpack 0x14008e670). The handler (HandleGameMessage case 0x0172,
  0x1403ef0e3) stores both and runs the client events of type 9 again: 137 and 183, "SpellSlinger
  Void Plane Sky", whose prerequisite 28187 (type 232) asks for plane 4 in `planes_seen`
  (0x14049e610). While it holds, the client draws the Void's sky (WorldSky 394). `seen_in` is stored
  and never read.

  The client keeps the masks until the next message, through a change of world and a logout: they
  are cleared only when the game starts. So every zone entry sends plane 1.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct seen_in: 1, planes_seen: 1

  @impl true
  def opcode, do: :server_plane_visibility_spell_slinger_void

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.seen_in, 8)
     |> PacketWriter.write_bits(p.planes_seen, 8)}
  end
end
