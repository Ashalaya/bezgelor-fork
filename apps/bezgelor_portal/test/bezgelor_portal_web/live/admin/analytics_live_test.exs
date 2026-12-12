defmodule BezgelorPortalWeb.Admin.AnalyticsLiveTest do
  @moduledoc """
  The analytics page loads, counts every character, asks each zone once per refresh and does not stop to
  sample the schedulers.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorPortalWeb.PageCost
  alias BezgelorWorld.WorldManager

  defp character do
    {:ok, owner} = Accounts.create_account("an#{System.unique_integer([:positive])}@test.local", "password")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "Portal", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(owner.id, %{
        realm_id: realm.id,
        name: "Ana#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647
      })

    character
  end

  defp online_in(zone_id) do
    account_id = System.unique_integer([:positive])
    :ok = WorldManager.register_session(account_id, System.unique_integer([:positive]), "Watcher", self())
    :ok = WorldManager.update_session_zone(account_id, zone_id, 1)
    on_exit(fn -> WorldManager.unregister_session(account_id) end)
  end

  # The value of the card titled `title`.
  defp card(html, title) do
    [_, value] = Regex.run(~r/<div class="text-2xl font-bold">\s*([^<]*?)\s*<\/div>\s*<div[^>]*>\s*#{title}/, html)
    value
  end

  test "the page loads with the real counts and the busiest zone by name", %{conn: conn} do
    character()
    character()
    PageCost.fake_zone(999_101, "Stand-in Vale", 1)
    # Other tests of the app leave sessions in the shared world manager: count from what is there.
    before = BezgelorWorld.Portal.online_player_count()
    online_in(999_101)

    {:ok, _view, html} = live(conn, ~p"/admin/analytics")

    assert card(html, "Total Characters") == Integer.to_string(Accounts.count_characters())
    assert card(html, "Online Players") == Integer.to_string(before + 1)
    assert html =~ "Stand-in Vale"
    assert html =~ "1 players"
  end

  test "a refresh asks each zone once and takes well under the old one second sample", %{conn: conn} do
    PageCost.fake_zone(999_102, "Stand-in Vale")
    {:ok, view, _html} = live(conn, ~p"/admin/analytics")
    PageCost.zone_calls()

    {micros, _} =
      :timer.tc(fn ->
        send(view.pid, :refresh)
        render(view)
      end)

    IO.puts("analytics refresh: #{div(micros, 1000)} ms")
    assert PageCost.zone_calls() == 1
    assert micros < 900_000
  end
end
