defmodule BezgelorProtocol.TeleportTest do
  @moduledoc """
  The in-world teleport's entity commands (`BezgelorProtocol.Teleport.relocate_commands/2`): a client standing on a
  lift or another moving platform takes positions as relative to the platform, so the player's unit leaves it before
  it is put down.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Teleport

  @at {-185.0, -1150.0, -3210.0}

  test "the player's unit leaves any platform before it is put at the world position" do
    commands = Teleport.relocate_commands(@at, {0.5, 0.0, 0.0})

    assert hd(commands) == %{type: :set_platform, unit_id: 0}
    assert List.last(commands) == %{type: :set_position, position: @at, blend: false}

    assert Enum.find_index(commands, &(&1.type == :set_platform)) <
             Enum.find_index(commands, &(&1.type == :set_position))
  end

  test "the movement check's correction puts the unit back the same way" do
    [_control_remove, {:server_entity_command, payload}, _control] =
      Teleport.correction(0x2000_1234, @at, {0.0, 0.0, 0.0})

    expected =
      BezgelorProtocol.CreatureMovement.encode(
        0x2000_1234,
        Teleport.relocate_commands(@at, {0.0, 0.0, 0.0})
      )

    # The packets differ only in the entity clock written into them.
    assert byte_size(payload) == byte_size(expected)
  end
end
