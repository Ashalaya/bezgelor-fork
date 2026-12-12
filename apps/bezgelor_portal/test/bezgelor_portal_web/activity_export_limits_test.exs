defmodule BezgelorPortalWeb.ActivityExportLimitsTest do
  @moduledoc """
  The player's own export (`/activity/export/csv`, `/activity/export/json`) is streamed in chunks,
  stops at a row cap (events and combat rollups alike), and is limited per account per hour
  (`config :bezgelor_portal, :activity_export`), so one signed-in player cannot make the server hold
  their whole history in memory over and over.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag no_client_data: :database

  alias Bezgelor.Events.{Event, Taxonomy}
  alias Bezgelor.Events.Schema.Rollup
  alias Bezgelor.Events.Sink.Postgres

  defp name(prefix),
    do:
      prefix <>
        (System.unique_integer([:positive])
         |> Integer.to_string()
         |> String.to_charlist()
         |> Enum.map(&(&1 + 49))
         |> to_string())

  defp limits(opts) do
    before = Application.fetch_env(:bezgelor_portal, :activity_export)
    Application.put_env(:bezgelor_portal, :activity_export, opts)

    on_exit(fn ->
      case before do
        {:ok, value} -> Application.put_env(:bezgelor_portal, :activity_export, value)
        :error -> Application.delete_env(:bezgelor_portal, :activity_export)
      end
    end)
  end

  defp history(account, n) do
    character = BezgelorDb.DataCase.create_character!(account.id, %{name: name("Export")})
    now = System.os_time(:microsecond)

    rows =
      for i <- 1..n,
          do:
            Event.to_row(
              Taxonomy.fetch(:quest_completed),
              %{character_id: character.id, quest_id: 4000 + i},
              now - i
            )

    :ok = Postgres.write_events(rows)

    minute = DateTime.utc_now() |> DateTime.truncate(:second) |> Map.put(:second, 0)

    for i <- 1..n do
      BezgelorDb.Repo.insert!(%Rollup{
        minute: DateTime.add(minute, -60 * i),
        type: "combat.cast",
        scope: "character",
        scope_key: Integer.to_string(character.id),
        field: "count",
        count: 1,
        sum: 1.0
      })
    end

    character
  end

  test "the CSV export is sent in chunks and stops at the row cap", %{conn: conn, admin: me} do
    limits(max_rows: 3, per_hour: 10)
    history(me, 5)

    res = get(conn, ~p"/activity/export/csv")

    assert res.state == :chunked
    assert response(res, 200) |> String.trim() |> String.split("\r\n") |> length() == 1 + 3
  end

  test "the JSON export is sent in chunks and stops at the row cap, rollups too", %{
    conn: conn,
    admin: me
  } do
    limits(max_rows: 3, per_hour: 10)
    character = history(me, 5)

    res = get(conn, ~p"/activity/export/json")

    assert res.state == :chunked
    json = json_response(res, 200)
    assert length(json["events"]) == 3
    assert length(json["combat_rollups"]) == 3
    assert character.name in json["account_characters"]
    assert json["generated_at"]
  end

  test "an account with no history gets an empty, valid export", %{conn: conn} do
    limits(max_rows: 3, per_hour: 10)

    json = conn |> get(~p"/activity/export/json") |> json_response(200)
    assert json["events"] == []
    assert json["combat_rollups"] == []
    assert json["account_characters"] == []
  end

  test "exports beyond the hourly limit are refused", %{conn: conn, admin: me} do
    limits(max_rows: 100, per_hour: 2)
    history(me, 1)

    assert conn |> get(~p"/activity/export/csv") |> response(200)
    assert conn |> get(~p"/activity/export/json") |> response(200)
    assert conn |> get(~p"/activity/export/csv") |> response(429) =~ "Too many exports"
  end

  test "the defaults are 100 000 rows and 3 exports an hour" do
    limits([])

    assert BezgelorPortalWeb.EventStreamExportController.player_limits() == %{
             max_rows: 100_000,
             per_hour: 3
           }
  end
end
