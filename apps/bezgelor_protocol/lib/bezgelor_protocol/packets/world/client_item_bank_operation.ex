defmodule BezgelorProtocol.Packets.World.ClientItemBankOperation do
  @moduledoc """
  ClientItemBankOperation (0x00B6): the client's right-click on an item while
  the bank is open. It moves the item to the bank, or from the bank to the bags,
  and leaves the choice of slot to the server.

  Layout: `Guid u64, ToBank 1 bit`. The client's pack function for 0x00B6 writes
  64 bits and then one more (`Msg_00b6_Unk_pack`, 16-byte struct). The meaning of
  the bit is not confirmed from the client. The direction is also implied by
  where the item is, and the server uses that (see
  `BezgelorWorld.Handler.ItemBankOperationHandler`).
  """
  @behaviour BezgelorProtocol.Packet.Readable

  alias BezgelorProtocol.PacketReader

  defstruct [:guid, :to_bank]

  @type t :: %__MODULE__{guid: non_neg_integer(), to_bank: boolean()}

  @impl true
  def opcode, do: :client_item_bank_operation

  @impl true
  def read(reader) do
    with {:ok, guid, reader} <- PacketReader.read_uint64(reader),
         {:ok, bit, reader} <- PacketReader.read_bit(reader) do
      {:ok, %__MODULE__{guid: guid, to_bank: bit == 1}, reader}
    end
  end
end
