defmodule BezgelorProtocol.Packets.World.ServerExperienceGained do
  @moduledoc """
  ServerExperienceGained (0x01AC): the player gained experience.

  Layout (NexusForever `ServerExperienceGained`, bit-packed):

  ```
  total_xp_gained     : uint32 - everything gained, including rest and signature bonus
  rest_xp_amount      : uint32
  signature_xp_amount : uint32
  reason              : uint32 - ExpReason (2 KillCreature, 3 Quest, ...)
  unit_target         : uint32
  ```

  The client (0x1403c8760) adds total_xp_gained to its experience and takes rest_xp_amount off its
  rest pool (32-bit, wrapping), redraws the experience bar, and stops there when total_xp_gained is
  0: no number floats up. The only other place found that writes the pool (player +0x1688) is the
  player create at world entry, so a pool that grew is sent as a negative rest_xp_amount
  (`rest_gained/1`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  # NexusForever ExpReason
  @reason_cheat 1
  @reason_kill_creature 2
  @reason_quest 3

  def reason_cheat, do: @reason_cheat
  def reason_kill_creature, do: @reason_kill_creature
  def reason_quest, do: @reason_quest

  @type t :: %__MODULE__{
          total_xp_gained: non_neg_integer(),
          rest_xp_amount: non_neg_integer(),
          signature_xp_amount: non_neg_integer(),
          reason: non_neg_integer(),
          unit_target: non_neg_integer()
        }

  defstruct total_xp_gained: 0,
            rest_xp_amount: 0,
            signature_xp_amount: 0,
            reason: 0,
            unit_target: 0

  @doc "The packet that tells the client its rest pool changed by `amount` (the moduledoc)."
  @spec rest_gained(integer()) :: t()
  def rest_gained(amount), do: %__MODULE__{rest_xp_amount: Bitwise.band(-amount, 0xFFFFFFFF)}

  @impl true
  def opcode, do: :server_experience_gained

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint32(p.total_xp_gained)
     |> PacketWriter.write_uint32(p.rest_xp_amount)
     |> PacketWriter.write_uint32(p.signature_xp_amount)
     |> PacketWriter.write_uint32(p.reason)
     |> PacketWriter.write_uint32(p.unit_target)}
  end
end
