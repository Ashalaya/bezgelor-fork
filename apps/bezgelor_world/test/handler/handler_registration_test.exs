defmodule BezgelorWorld.HandlerRegistrationTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.Opcode
  alias BezgelorWorld.HandlerRegistration

  # Dispatch turns the number into an atom with Opcode.from_integer/1 and looks the handler
  # up by that atom (PacketRegistry.lookup/1), so a handler is only reachable if the atom it
  # is registered under and the number's atom agree. A regenerated opcode table that renames
  # a number would otherwise leave its handler dead with nothing but a log line.
  test "every world handler is reachable by its number" do
    for {opcode, handler} <- HandlerRegistration.registrations() do
      assert {:ok, value} = Opcode.fetch(opcode),
             "#{inspect(handler)} registered on unknown opcode #{opcode}"

      assert {:ok, atom} = Opcode.from_integer(value)

      assert Opcode.canonical(atom) == Opcode.canonical(opcode),
             "#{inspect(handler)} on #{opcode}: the number arrives as #{atom}"
    end
  end
end
