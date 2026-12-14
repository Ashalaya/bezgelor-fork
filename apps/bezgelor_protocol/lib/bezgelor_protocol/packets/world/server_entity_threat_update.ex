defmodule BezgelorProtocol.Packets.World.ServerEntityThreatUpdate do
  @moduledoc """
  ServerEntityThreatUpdate (0x090A): the threat a unit holds against one target (NexusForever
  `ThreatLevel`).

  The client stores it in the unit's own threat map, keyed by the target (WildStar64.exe
  0x14045bdc0, the function ServerEntityTargetUnit's threat goes through as well): a non-zero
  `threat_level` sets the target's entry, 0 erases it. `Unit:GetDispositionTo` (0x14045a950)
  answers Hostile for a unit whose map holds the player with a non-zero value, whatever the
  factions say: this is what turns a neutral creature that fights the player hostile. The client
  fires TargetedByUnit / UnTargetedByUnit from the same function.

  `unit_id` uint32, `target_id` uint32, `threat_level` uint32.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct unit_id: 0, target_id: 0, threat_level: 0

  @impl true
  def opcode, do: :server_entity_threat_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint32(p.unit_id)
     |> PacketWriter.write_uint32(p.target_id)
     |> PacketWriter.write_uint32(p.threat_level)}
  end
end
