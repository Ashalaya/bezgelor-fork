defmodule BezgelorProtocol.Packets.World.ServerSpellVisualEffectRemoveList do
  @moduledoc """
  ServerSpellVisualEffectRemoveList (0x077E): visual effects taken off, by the handle they were put on with
  (`ServerSpellVisualListAdd`'s `effect_id`).

  `count` uint32, then each handle as a uint32, bit-packed (NexusForever `ServerSpellVisualEffectRemoveList`;
  docs/community/protocol/messages.json: the client's struct is 16 bytes, the fields match).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct effect_ids: []

  @impl true
  def opcode, do: :server_spell_visual_effect_remove_list

  @impl true
  def write(%__MODULE__{effect_ids: ids}, writer) do
    writer = PacketWriter.write_uint32_bits(writer, length(ids))
    {:ok, Enum.reduce(ids, writer, &PacketWriter.write_uint32_bits(&2, &1))}
  end
end
