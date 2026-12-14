defmodule BezgelorProtocol.Packets.World.ServerEntityStatUpdateInteger do
  @moduledoc """
  ServerEntityStatUpdateInteger: a unit's integer stat changed (NexusForever
  `ServerEntityStatUpdateInteger`, same `StatValueUpdate` as the float version
  with an integer value), e.g. Stat Level (10) on level up.

  `unit_id` uint32, `stat` 5 bits, `value` uint32.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct unit_id: 0, stat: 0, value: 0

  @stat_level 10

  # Stat 11, MentorLevel in NexusForever: the level a scaled player plays at.
  # Client check: 11 = 10 on a level 50 player gives GetBasicStats().nEffectiveLevel
  # 10, GetLevel() 10 and IsMentoring() true; 0 clears it. Stat 13 does nothing.
  @stat_mentor_level 11

  @stat_sheathed 15

  @doc "Stat Level."
  def stat_level, do: @stat_level

  @doc "Stat MentorLevel (NexusForever's name): the effective level of a scaled player."
  def stat_mentor_level, do: @stat_mentor_level

  @doc "Stat Sheathed: 0 weapons out, 1 sheathed."
  def stat_sheathed, do: @stat_sheathed

  @impl true
  def opcode, do: :server_entity_stat_update_integer

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint32(p.unit_id)
     |> PacketWriter.write_bits(p.stat, 5)
     |> PacketWriter.write_uint32(p.value)}
  end
end
