defmodule BezgelorPortalWeb.Admin.AdminEventPermissionsTest do
  @moduledoc """
  Every action of an admin page is checked on the server, not only by the buttons it shows
  (`BezgelorPortalWeb.AdminEvents`): a staff account that may open a page but lacks an action's key
  is refused when it pushes that action's event by hand, and nothing changes. An event a page does
  not declare is refused too.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false

  import Ecto.Query

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, ChatModeration, Inventory, Realms, Repo}
  alias BezgelorDb.Schema.AdminAuditLog
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  defp account do
    {:ok, account} =
      Accounts.create_account(
        "target#{System.unique_integer([:positive])}@test.local",
        "password"
      )

    account
  end

  defp character(attrs \\ %{}) do
    owner = account()

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "Portal", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(
        owner.id,
        Map.merge(
          %{
            realm_id: realm.id,
            name: "Perm#{System.unique_integer([:positive])}",
            sex: 0,
            race: 1,
            class: 1,
            level: 3,
            faction_id: 167,
            world_id: 426,
            world_zone_id: 35,
            location_x: 1.0,
            location_y: 2.0,
            location_z: 3.0
          },
          attrs
        )
      )

    character
  end

  defp audited?(action), do: Repo.exists?(from(l in AdminAuditLog, where: l.action == ^action))

  defp refused?(html, key), do: html =~ "You don&#39;t have the #{key} permission"

  test "each listed page declares exactly the events its module handles" do
    for {view, events} <- BezgelorPortalWeb.AdminEvents.all() do
      source = view.module_info(:compile)[:source] |> to_string() |> File.read!()

      handled =
        ~r/def handle_event\("([a-z_0-9]+)"/
        |> Regex.scan(source, capture: :all_but_first)
        |> List.flatten()
        |> Enum.uniq()
        |> Enum.sort()

      assert handled == events |> Map.keys() |> Enum.sort(), inspect(view)
    end
  end

  describe "the user page, with users.view only" do
    @describetag permissions: ["users.view"]

    test "ban, unban, password reset, delete and restore are refused", %{conn: conn} do
      user = account()
      {:ok, view, _html} = live(conn, ~p"/admin/users/#{user.id}")

      html = render_hook(view, "ban_account", %{"reason" => "x", "duration" => "7"})
      assert refused?(html, "users.ban")
      assert Accounts.get_active_suspension(user) == nil

      html = render_hook(view, "reset_password", %{})
      assert refused?(html, "users.reset_password")
      refute audited?("user.reset_password")

      html = render_hook(view, "delete_account", %{})
      assert refused?(html, "users.delete")
      assert Accounts.get_by_id(user.id).deleted_at == nil

      {:ok, _} = Accounts.create_suspension(user, "standing ban", 7)
      {:ok, view, _html} = live(conn, ~p"/admin/users/#{user.id}")
      html = render_hook(view, "unban", %{})
      assert refused?(html, "users.unban")
      assert Accounts.get_active_suspension(user)

      {:ok, _} = Accounts.soft_delete_account(user)
      {:ok, view, _html} = live(conn, ~p"/admin/users/#{user.id}")
      html = render_hook(view, "restore_account", %{})
      assert refused?(html, "users.restore")
      refute audited?("user.restore")
    end

    test "an event the page does not declare is refused", %{conn: conn} do
      user = account()
      {:ok, view, _html} = live(conn, ~p"/admin/users/#{user.id}")

      assert render_hook(view, "no_such_action", %{}) =~ "That action is not available"
      assert Process.alive?(view.pid)
    end

    test "opening and closing the dialogs still works", %{conn: conn} do
      user = account()
      {:ok, view, _html} = live(conn, ~p"/admin/users/#{user.id}")

      render_hook(view, "show_ban_modal", %{})
      assert render_hook(view, "hide_ban_modal", %{}) =~ user.email
    end
  end

  describe "the user page, with users.ban" do
    @describetag permissions: ["users.view", "users.ban"]

    test "the ban goes through", %{conn: conn} do
      user = account()
      {:ok, view, _html} = live(conn, ~p"/admin/users/#{user.id}")

      render_hook(view, "ban_account", %{"reason" => "Cheating", "duration" => "7"})
      assert Accounts.get_active_suspension(user)
    end
  end

  describe "the character page, with characters.view only" do
    @describetag permissions: ["characters.view"]

    test "level, teleport, rename, currency, items, duel setting, delete and restore are refused",
         %{conn: conn} do
      character = character()
      {:ok, view, _html} = live(conn, ~p"/admin/characters/#{character.id}")

      html = render_hook(view, "set_level", %{"level" => "20"})
      assert refused?(html, "characters.modify_level")

      html = render_hook(view, "teleport", %{"x" => "100.0", "y" => "200.0", "z" => "300.0"})
      assert refused?(html, "characters.teleport")

      html =
        render_hook(view, "rename", %{"name" => "Renamed#{System.unique_integer([:positive])}"})

      assert refused?(html, "characters.rename")

      html = render_hook(view, "grant_currency", %{"type" => "1", "amount" => "5000"})
      assert refused?(html, "characters.modify_currency")

      html = render_hook(view, "grant_item", %{"item_id" => "1", "quantity" => "1"})
      assert refused?(html, "characters.modify_items")

      html = render_hook(view, "toggle_ignore_duels", %{})
      assert refused?(html, "characters.manage_duels")

      html = render_hook(view, "delete_character", %{})
      assert refused?(html, "characters.delete")

      after_all = Characters.get_character_for_admin(character.id)
      assert after_all.level == 3
      assert after_all.name == character.name
      assert {after_all.location_x, after_all.location_y, after_all.location_z} == {1.0, 2.0, 3.0}
      assert (after_all.flags || 0) == (character.flags || 0)
      assert after_all.deleted_at == nil
      assert Inventory.get_currency(character.id, :gold) == 0
      refute audited?("character.grant_item")

      {:ok, deleted} = Characters.admin_delete_character(after_all)
      {:ok, view, _html} = live(conn, ~p"/admin/characters/#{deleted.id}")
      html = render_hook(view, "restore_character", %{})
      assert refused?(html, "characters.restore")
      assert Characters.get_character_for_admin(deleted.id).deleted_at != nil
    end
  end

  describe "the character page, with characters.modify_level" do
    @describetag permissions: ["characters.view", "characters.modify_level"]

    test "setting the level goes through", %{conn: conn} do
      character = character()
      {:ok, view, _html} = live(conn, ~p"/admin/characters/#{character.id}")

      assert render_hook(view, "set_level", %{"level" => "20"}) =~ "Level set to 20"
      assert Characters.get_character_for_admin(character.id).level == 20
    end
  end

  describe "the economy page" do
    @tag permissions: ["economy.view_stats"]
    test "a currency gift is refused with economy.view_stats only", %{conn: conn} do
      character = character()
      {:ok, view, _html} = live(conn, ~p"/admin/economy")

      html =
        render_hook(view, "send_gift", %{
          "recipient" => character.name,
          "gift_type" => "currency",
          "currency_type" => "1",
          "amount" => "5000"
        })

      assert refused?(html, "economy.grant_currency")
      assert Inventory.get_currency(character.id, :gold) == 0
    end

    @tag permissions: ["economy.view_stats", "economy.grant_currency"]
    test "a currency gift goes through with economy.grant_currency", %{conn: conn} do
      character = character()
      {:ok, view, _html} = live(conn, ~p"/admin/economy")

      render_hook(view, "send_gift", %{
        "recipient" => character.name,
        "gift_type" => "currency",
        "currency_type" => "1",
        "amount" => "5000"
      })

      assert Inventory.get_currency(character.id, :gold) == 5000
    end
  end

  describe "the duels page, with characters.view only" do
    @describetag permissions: ["characters.view"]

    # A duel challenge pending in a running zone instance, between two "players" whose
    # connection is this test process (as DuelsLiveTest).
    defp pending_duel do
      world_id = 59_000 + rem(System.unique_integer([:positive]), 900)

      {:ok, _} =
        InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Duel Zone"})

      on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
      zone = {world_id, 1}

      for {id, x} <- [{401, 0.0}, {402, 3.0}] do
        entity = %Entity{
          guid: EntityId.player(id),
          type: :player,
          name: "P#{id}",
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

      Instance.set_target(zone, EntityId.player(401), EntityId.player(402))
      Instance.duel(zone, EntityId.player(401), :initiate)
      _ = Instance.info(zone)
      world_id
    end

    test "ending a duel is refused", %{conn: conn} do
      world_id = pending_duel()
      [duel] = BezgelorWorld.Portal.list_active_duels() |> Enum.filter(&(&1.zone_id == world_id))

      {:ok, view, _html} = live(conn, ~p"/admin/duels")

      html =
        render_hook(view, "end_duel", %{
          "zone" => to_string(duel.zone_id),
          "instance" => to_string(duel.instance_id),
          "duel" => to_string(duel.id)
        })

      assert refused?(html, "characters.manage_duels")
      refute audited?("duels.end")

      assert [_] =
               BezgelorWorld.Portal.list_active_duels() |> Enum.filter(&(&1.zone_id == world_id))
    end
  end

  describe "the chat page, with chat.view_logs only" do
    @describetag permissions: ["chat.view_logs"]

    test "erasing a player's logged lines is refused", %{conn: conn} do
      character = character()

      ChatModeration.insert_logs([
        %{
          channel_type: 6,
          sender_character_id: character.id,
          sender_name: character.name,
          recipient_name: "Recipient",
          text: "evidence",
          gm: false
        }
      ])

      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      html = render_hook(view, "delete_logs", %{"name" => character.name})

      assert refused?(html, "chat.delete_logs")
      assert [%{text: "evidence"}] = ChatModeration.search()
      refute audited?("chat.delete_logs")
    end
  end
end
