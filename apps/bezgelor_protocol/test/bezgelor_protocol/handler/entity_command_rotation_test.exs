defmodule BezgelorProtocol.Handler.EntityCommandRotationTest do
  @moduledoc """
  A facing that is not a SetRotation (SetRotationFaceUnit, SetRotationFacePosition) in a client
  entity command must never reach the connection's `entity.rotation` as anything but a coordinate
  triple: the periodic save and the logout write destructure it as one. The facing a unit (the
  client's lock while it targets or attacks a creature, 1073749730 in the 1.2.0 journal) used to be
  stored as the rotation itself, `{:face_unit, guid}`, and `PositionSave.queue/3` crashed the
  connection with a MatchError on its next save.
  """
  use BezgelorDb.DataCase

  alias BezgelorProtocol.{PacketWriter, PositionSave}
  alias BezgelorProtocol.Handler.EntityCommandHandler

  @start {10.0, 20.0, 30.0}
  @start_rotation {0.5, 0.0, 0.0}
  @unit 0x4000_1EE2

  setup do
    previous = Application.get_env(:bezgelor_protocol, :trust_checks)
    Application.put_env(:bezgelor_protocol, :trust_checks, movement: [mode: :off])
    on_exit(fn -> Application.put_env(:bezgelor_protocol, :trust_checks, previous) end)

    {_account, character} = account_with_character()
    %{character: character}
  end

  defp vec3(w, {x, y, z}),
    do:
      w
      |> PacketWriter.write_float32(x)
      |> PacketWriter.write_float32(y)
      |> PacketWriter.write_float32(z)

  # One entity command packet: SetPosition (2) when `position` is given, then the facing.
  defp packet(position, facing_command) do
    head =
      PacketWriter.new()
      |> PacketWriter.write_uint32(5)
      |> PacketWriter.write_uint32(if(position, do: 2, else: 1))

    head =
      if position,
        do: head |> PacketWriter.write_bits(2, 5) |> vec3(position) |> PacketWriter.write_bits(1, 1),
        else: head

    facing_command.(head) |> PacketWriter.flush_bits() |> PacketWriter.to_binary()
  end

  # SetRotationFaceUnit (18): unit id, blend bit.
  defp face_unit(w),
    do: w |> PacketWriter.write_bits(18, 5) |> PacketWriter.write_uint32(@unit) |> PacketWriter.write_bits(1, 1)

  # SetRotationFacePosition (19): position, blend bit.
  defp face_position(w),
    do: w |> PacketWriter.write_bits(19, 5) |> vec3({15.0, 20.0, 35.0}) |> PacketWriter.write_bits(1, 1)

  # SetRotation (14): yaw, pitch, roll, blend bit.
  defp set_rotation(w),
    do: w |> PacketWriter.write_bits(14, 5) |> vec3({1.25, 0.0, 0.0}) |> PacketWriter.write_bits(1, 1)

  defp state(character_id) do
    %{
      session_data: %{
        character_id: character_id,
        in_world: true,
        entity: %{position: @start, rotation: @start_rotation},
        last_position_save: nil
      }
    }
  end

  # The save of the connection's place, as the periodic save runs it: it must not raise.
  defp save_does_not_raise(state, character_id) do
    assert :ok = PositionSave.queue(character_id, state.session_data.entity, nil)
  end

  defp assert_triple_rotation(state) do
    rotation = state.session_data.entity.rotation
    assert match?({_, _, _}, rotation), "rotation is not a triple: #{inspect(rotation)}"
    assert Enum.all?(Tuple.to_list(rotation), &is_number/1)
  end

  test "SetPosition beside SetRotationFaceUnit keeps a triple rotation and saves", %{
    character: character
  } do
    assert {:ok, state} =
             EntityCommandHandler.handle(
               packet({15.0, 20.0, 35.0}, &face_unit/1),
               state(character.id)
             )

    assert state.session_data.entity.position == {15.0, 20.0, 35.0}
    assert_triple_rotation(state)
    save_does_not_raise(state, character.id)
  end

  test "a SetRotationFaceUnit alone keeps the previous rotation and saves", %{
    character: character
  } do
    assert {:ok, state} = EntityCommandHandler.handle(packet(nil, &face_unit/1), state(character.id))

    assert state.session_data.entity.rotation == @start_rotation
    assert state.session_data.entity.position == @start
    save_does_not_raise(state, character.id)
  end

  test "SetPosition beside SetRotationFacePosition keeps a triple rotation and saves", %{
    character: character
  } do
    assert {:ok, state} =
             EntityCommandHandler.handle(packet({15.0, 20.0, 35.0}, &face_position/1), state(character.id))

    assert state.session_data.entity.position == {15.0, 20.0, 35.0}
    assert_triple_rotation(state)
    save_does_not_raise(state, character.id)
  end

  test "a SetRotationFacePosition alone keeps the previous rotation and saves", %{
    character: character
  } do
    assert {:ok, state} =
             EntityCommandHandler.handle(packet(nil, &face_position/1), state(character.id))

    assert state.session_data.entity.rotation == @start_rotation
    save_does_not_raise(state, character.id)
  end

  test "the periodic save of a face-unit rotation writes no turn and does not raise", %{
    character: character
  } do
    entity = %{position: @start, rotation: {:face_unit, @unit}}
    assert :ok = PositionSave.queue(character.id, entity, nil)
  end

  test "a SetRotation still turns the connection's rotation to its triple", %{
    character: character
  } do
    assert {:ok, state} =
             EntityCommandHandler.handle(packet(nil, &set_rotation/1), state(character.id))

    assert state.session_data.entity.rotation == {1.25, 0.0, 0.0}
    save_does_not_raise(state, character.id)
  end
end
