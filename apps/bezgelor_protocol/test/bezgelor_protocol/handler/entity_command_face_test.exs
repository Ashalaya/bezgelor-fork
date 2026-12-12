defmodule BezgelorProtocol.Handler.EntityCommandFaceTest do
  @moduledoc """
  A facing command (SetRotationFaceUnit, SetRotationFacePosition) in a client entity command, with
  the periodic position save due, goes through `EntityCommandHandler.handle/2` the way the live
  connection runs it. A facing-only packet has no position, so it must neither overwrite the
  connection's place nor reach the save; a packet with a SetPosition beside the facing saves the
  coordinate triple it carries and nothing else.
  """
  use BezgelorDb.DataCase

  alias BezgelorProtocol.{PacketWriter, PositionSave}
  alias BezgelorProtocol.Handler.EntityCommandHandler

  @start {10.0, 20.0, 30.0}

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

  # SetRotationFaceUnit (18) with a unit id and a blend bit, alone.
  defp face_unit_only(unit) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(5)
    |> PacketWriter.write_uint32(1)
    |> PacketWriter.write_bits(18, 5)
    |> PacketWriter.write_uint32(unit)
    |> PacketWriter.write_bits(1, 1)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  # SetPosition, then SetRotationFaceUnit.
  defp position_and_face(position, unit) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(5)
    |> PacketWriter.write_uint32(2)
    |> PacketWriter.write_bits(2, 5)
    |> vec3(position)
    |> PacketWriter.write_bits(1, 1)
    |> PacketWriter.write_bits(18, 5)
    |> PacketWriter.write_uint32(unit)
    |> PacketWriter.write_bits(1, 1)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  defp state(character_id) do
    %{
      session_data: %{
        character_id: character_id,
        in_world: true,
        entity: %{position: @start, rotation: {0.0, 0.0, 0.0}},
        last_position_save: nil
      }
    }
  end

  test "a face-unit command alone does not move the place or reach the periodic save", %{
    character: character
  } do
    assert {:ok, state} =
             EntityCommandHandler.handle(face_unit_only(0x4000_C863), state(character.id))

    assert state.session_data.entity.position == @start
    assert state.session_data.last_position_save == nil
    assert PositionSave.due?(state.session_data, System.monotonic_time(:millisecond))
  end

  test "a face-unit command beside a SetPosition moves the place to the triple it carries", %{
    character: character
  } do
    assert {:ok, state} =
             EntityCommandHandler.handle(
               position_and_face({15.0, 20.0, 35.0}, 0x4000_C863),
               state(character.id)
             )

    assert state.session_data.entity.position == {15.0, 20.0, 35.0}
  end
end
