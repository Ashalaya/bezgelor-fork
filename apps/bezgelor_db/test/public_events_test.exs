defmodule BezgelorDb.PublicEventsTest do
  use BezgelorDb.DataCase, async: true

  alias BezgelorDb.PublicEvents

  @now ~U[2026-12-07 12:00:00.000000Z]

  defp run(event_id, result, participants) do
    {:ok, _} =
      PublicEvents.record_run(
        %{event_id: event_id, world_id: 382, result: result, started_at: @now, finished_at: @now},
        for({cid, r} <- participants, do: %{character_id: cid, result: r})
      )
  end

  test "succeeded?/2: only a successful participation in that event counts" do
    {_, %{id: c1}} = account_with_character()
    {_, %{id: c2}} = account_with_character()
    {_, %{id: c3}} = account_with_character()

    run(145, "failure", [{c1, "failure"}])
    refute PublicEvents.succeeded?(c1, 145)

    run(148, "success", [{c1, "success"}])
    refute PublicEvents.succeeded?(c1, 145)
    assert PublicEvents.succeeded?(c1, 148)

    run(145, "success", [{c1, "success"}, {c2, "success"}])
    assert PublicEvents.succeeded?(c1, 145)
    assert PublicEvents.succeeded?(c2, 145)
    refute PublicEvents.succeeded?(c3, 145)
  end
end
