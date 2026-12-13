defmodule BezgelorProtocol.PositionSaveQueueTest do
  @moduledoc """
  `PositionSave.queue/3` runs in the connection process on every periodic save. A place that is
  not a coordinate triple (a face-unit command's guid in the position slot, seen in the live
  journal of 1.2.0 on 2026-12-09) must be skipped, never crash the connection. A coordinate
  triple still queues and is written.
  """
  use BezgelorDb.DataCase

  import ExUnit.CaptureLog

  alias BezgelorDb.{Characters, WriteBehind}
  alias BezgelorProtocol.PositionSave

  # The guid of the journal's crash: `{:face_unit, 1073793123}` in the position slot.
  @face_unit {:face_unit, 1_073_793_123}

  setup do
    # The test config logs at :warning; the skip is a debug line, so raise the level for this test.
    previous = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: previous) end)

    {_account, character} = account_with_character()
    %{character: character}
  end

  test "a non-coordinate position is skipped: no crash, nothing written", %{character: character} do
    before = Characters.get_character(character.id)

    log =
      capture_log([level: :debug], fn ->
        assert PositionSave.queue(
                 character.id,
                 %{position: @face_unit, rotation: {0.0, 0.0, 0.0}},
                 nil
               ) ==
                 :ok
      end)

    assert log =~ "not a coordinate"
    assert :ok = WriteBehind.flush(character.id)
    saved = Characters.get_character(character.id)

    assert {saved.location_x, saved.location_y, saved.location_z} ==
             {before.location_x, before.location_y, before.location_z}
  end

  test "the skip is logged once per connection process", %{character: character} do
    log =
      capture_log([level: :debug], fn ->
        for _ <- 1..3,
            do: PositionSave.queue(character.id, %{position: @face_unit, rotation: nil}, nil)
      end)

    assert length(Regex.scan(~r/not a coordinate/, log)) == 1
  end

  test "a coordinate position still queues and is written", %{character: character} do
    entity = %{position: {12.5, 20.0, -30.0}, rotation: {1.0, 0.0, 0.0}}
    assert PositionSave.queue(character.id, entity, nil) == :ok
    assert :ok = WriteBehind.flush(character.id)

    saved = Characters.get_character(character.id)
    assert {saved.location_x, saved.location_y, saved.location_z} == {12.5, 20.0, -30.0}
  end
end
