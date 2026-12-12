defmodule BezgelorPortalWeb.Admin.ServerLiveCostTest do
  @moduledoc """
  The server page's ten-second refresh: one sweep of the zones and a fixed number of queries however many
  players are online, showing the same levels, addresses and zone names.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data
  @moduletag permissions: ["server.view_logs", "server.kick_players"]

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorPortalWeb.PageCost
  alias BezgelorWorld.WorldManager

  defp realm do
    List.first(Realms.list_realms()) ||
      elem(Realms.create_realm(%{name: "Portal", address: "127.0.0.1", port: 24000, type: :pve}), 1)
  end

  # A real account and character, online in `zone_id`.
  defp player(level, zone_id) do
    n = System.unique_integer([:positive])
    {:ok, account} = Accounts.create_account("srv#{n}@test.local", "password")

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm().id,
        name: "Srv#{n}",
        sex: 0,
        race: 1,
        class: 1,
        level: level,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647
      })

    online(account.id, character.id, character.name, zone_id)
    %{account: account, character: character}
  end

  defp online(account_id, character_id, name, zone_id) do
    :ok = WorldManager.register_session(account_id, character_id, name, self())
    :ok = WorldManager.update_session_zone(account_id, zone_id, 1)
    on_exit(fn -> WorldManager.unregister_session(account_id) end)
  end

  defp players_tab(view), do: view |> element("button[phx-value-tab=players]") |> render_click()

  defp row(html, name) do
    [row] = ~r/<tr.*?<\/tr>/s |> Regex.scan(html) |> List.flatten() |> Enum.filter(&(&1 =~ name))
    row
  end

  test "each row shows the character's level, the account's address and the zone", %{conn: conn} do
    PageCost.fake_zone(999_201, "Stand-in Vale")
    known = player(17, 999_201)
    deleted = player(5, 999_202)
    {:ok, _} = Characters.delete_character(deleted.account.id, deleted.character.id)
    # A session whose account and character are not in the database.
    online(900_000_001, 900_000_002, "Nobody", 999_201)

    {:ok, view, _html} = live(conn, ~p"/admin/server")
    html = players_tab(view)

    row = row(html, known.character.name)
    assert row =~ known.account.email
    assert row =~ "Stand-in Vale"
    assert row =~ ~r/>\s*17\s*</

    row = row(html, deleted.character.name)
    assert row =~ deleted.account.email
    assert row =~ "World 999202"
    assert row =~ ~r/>\s*\?\s*</

    row = row(html, "Nobody")
    assert row =~ "Unknown"
    assert row =~ ~r/>\s*\?\s*</
  end

  test "a refresh sweeps the zones once and its queries do not grow with the players", %{conn: conn} do
    PageCost.fake_zone(999_203, "Stand-in Vale")
    for level <- 1..10, do: player(level, 999_203)

    {:ok, view, _html} = live(conn, ~p"/admin/server")
    id = PageCost.count_queries(view.pid)
    on_exit(fn -> :telemetry.detach(id) end)
    PageCost.zone_calls()
    PageCost.queries()

    send(view.pid, :refresh)
    render(view)

    queries = PageCost.queries()
    calls = PageCost.zone_calls()
    IO.puts("server page refresh, 10 players: #{length(queries)} queries, #{calls} zone calls")

    assert calls == 1
    assert length(queries) <= 2
  end
end
