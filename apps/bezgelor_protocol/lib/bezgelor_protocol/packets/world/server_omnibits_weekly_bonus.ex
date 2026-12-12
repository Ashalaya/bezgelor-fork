defmodule BezgelorProtocol.Packets.World.ServerOmnibitsWeeklyBonus do
  @moduledoc """
  ServerOmnibitsWeeklyBonus (0x096F): the OmniBits the account has earned from experience this week, one
  uint32. The client keeps it for `GameLib.GetOmnibitsBonusInfo` (`nWeeklyBonusEarned`), whose
  `nWeeklyBonusMax` it works out itself (GameFormula 1251 x reward property 33); the XP bar's OmniBits
  tooltip shows what is left of the week (`BezgelorWorld.Account.OmniBits`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @type t :: %__MODULE__{earned: non_neg_integer()}

  defstruct earned: 0

  @impl true
  def opcode, do: :server_omnibits_weekly_bonus

  @impl true
  def write(%__MODULE__{} = p, writer), do: {:ok, PacketWriter.write_uint32(writer, p.earned)}
end
