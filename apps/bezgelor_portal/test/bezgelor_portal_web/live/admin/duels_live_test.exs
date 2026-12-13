defmodule BezgelorPortalWeb.Admin.DuelsLiveTest do
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  @moduletag permissions: ["characters.view", "characters.manage_duels", "server.view_logs"]

  import Ecto.Query

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Characters, Duels, Realms, Repo}
  alias BezgelorDb.Schema.AdminAuditLog
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  defp character(account, prefix) do
    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "Duel", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    suffix =
      System.unique_integer([:positive])
      |> Integer.to_string()
      |> String.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

    {:ok, c} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: prefix <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647
      })

    c
  end

  defp record(winner, loser, reason \\ "defeated") do
    now = DateTime.utc_now()

    {:ok, _} =
      Duels.record(%{
        challenger_id: winner.id,
        opponent_id: loser.id,
        challenger_name: winner.name,
        opponent_name: loser.name,
        winner_id: if(reason == "cancelled", do: nil, else: winner.id),
        loser_id: if(reason == "cancelled", do: nil, else: loser.id),
        reason: reason,
        cause: reason,
        world_id: 426,
        started_at: DateTime.add(now, -40, :second),
        ended_at: now,
        duration_ms: 40_000
      })
  end

  test "standings and recent duels", %{conn: conn, admin: admin} do
    a = character(admin, "Victor")
    b = character(admin, "Vanq")
    record(a, b)
    record(a, b, "left_area")

    {:ok, _view, html} = live(conn, ~p"/admin/duels")

    assert html =~ "Duels"
    assert html =~ "No duels in progress"
    assert html =~ a.name and html =~ b.name
    assert html =~ "Left the area"
    assert html =~ "Defeated"
  end

  # A duel challenge pending in a running zone instance, between two "players"
  # whose connection is this test process.
  defp pending_duel do
    world_id = 59_000 + rem(System.unique_integer([:positive]), 900)
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Duel Zone"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    zone = {world_id, 1}

    for {id, x} <- [{301, 0.0}, {302, 3.0}] do
      entity = %Entity{
        guid: EntityId.player(id),
        type: :player,
        name: "D#{id}",
        level: 3,
        position: {x, 0.0, 0.0},
        rotation: {0.0, 0.0, 0.0},
        health: 600,
        max_health: 600
      }

      character = %{
        id: id,
        name: "Duellist#{id}",
        race: 1,
        sex: 0,
        class: 1,
        level: 3,
        faction_id: 167,
        flags: 0
      }

      :ok = Instance.enter(zone, entity, character, self())
    end

    Instance.set_target(zone, EntityId.player(301), EntityId.player(302))
    Instance.duel(zone, EntityId.player(301), :initiate)
    _ = Instance.info(zone)
    world_id
  end

  test "a duel in progress is listed and a GM ends it (audited)", %{conn: conn} do
    world_id = pending_duel()

    {:ok, view, html} = live(conn, ~p"/admin/duels")
    assert html =~ "Duellist301"
    assert html =~ "Challenge pending"

    html = view |> element("button", "End duel") |> render_click()
    assert html =~ "Duel ended"
    assert html =~ "No duels in progress"

    # Both were told: ServerDuelResult reason 5 (cancelled).
    assert_receive {:"$gen_cast", {:send_packet, :server_duel_result, <<_::64, 5>>}}

    assert Repo.exists?(from(l in AdminAuditLog, where: l.action == "duels.end"))

    assert [] ==
             BezgelorWorld.Portal.list_active_duels() |> Enum.filter(&(&1.zone_id == world_id))
  end

  test "a character's duels tab: record, history, ignore setting (audited)", %{
    conn: conn,
    admin: admin
  } do
    a = character(admin, "Tabber")
    b = character(admin, "Other")
    record(a, b)
    record(b, a, "forfeit")
    record(a, b, "cancelled")

    {:ok, view, _html} = live(conn, ~p"/admin/characters/#{a.id}")
    html = view |> element("button[phx-value-tab=duels]") |> render_click()

    assert html =~ "Duels won"
    assert view |> element("#duel-wins") |> render() =~ "1"
    assert view |> element("#duel-losses") |> render() =~ "1"
    assert html =~ "Cancelled (cancelled)"
    assert view |> element("#ignore-duels") |> render() =~ "No"

    view |> element("button", "Ignore duel requests") |> render_click()
    assert view |> element("#ignore-duels") |> render() =~ "Yes"
    assert Characters.get_character(a.id).flags == 0x8
    assert Repo.exists?(from(l in AdminAuditLog, where: l.action == "character.ignore_duels"))
  end

  test "a player sees its character's duels (read-only)", %{conn: conn, admin: admin} do
    a = character(admin, "Mine")
    b = character(admin, "Rival")
    record(b, a)

    {:ok, view, _html} = live(conn, ~p"/characters/#{a.id}")
    html = view |> element("button[phx-value-tab=duels]") |> render_click()

    assert html =~ "Duels lost"
    assert view |> element("#duel-losses") |> render() =~ "1"
    assert html =~ b.name
    refute html =~ "Ignore duel requests"
  end
end
