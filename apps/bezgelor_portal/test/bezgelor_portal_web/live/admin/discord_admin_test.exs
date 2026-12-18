defmodule BezgelorPortalWeb.Admin.DiscordAdminTest do
  @moduledoc """
  The staff side of Discord linking (issue #2048): the link on the admin user and character
  pages, the lookup by numeric Discord user id (behind `users.view`), and a rename done on a
  Discord request, which must come from the Discord user linked to the character's account and
  is audited with that id.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data
  @moduletag permissions: ["users.view", "characters.view", "characters.rename"]

  import Ecto.Query

  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorDb.Schema.AdminAuditLog

  @discord_id "112233445566778899"
  @other_discord_id "998877665544332211"

  defp player do
    {:ok, account} =
      Accounts.create_account("p#{System.unique_integer([:positive])}@test.local", "password")

    account
  end

  defp linked_player do
    {:ok, account} =
      Accounts.link_discord(player(), %{id: @discord_id, username: "alice_on_discord"})

    account
  end

  defp character(owner) do
    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "Portal", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(owner.id, %{
        realm_id: realm.id,
        name: "Dl#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 1,
        world_zone_id: 1
      })

    character
  end

  describe "the user page" do
    test "shows the Discord id, the name at link time and the date", %{conn: conn} do
      account = linked_player()
      {:ok, view, _} = live(conn, ~p"/admin/users/#{account.id}")
      line = view |> element("#discord-link-status") |> render()
      assert line =~ @discord_id
      assert line =~ "alice_on_discord"
      assert line =~ Calendar.strftime(account.discord_linked_at, "%Y-%m-%d")
    end

    test "says not linked", %{conn: conn} do
      account = player()
      {:ok, view, _} = live(conn, ~p"/admin/users/#{account.id}")
      assert view |> element("#discord-link-status") |> render() =~ "Not linked"
    end
  end

  describe "the staff unlink" do
    @describetag permissions: ["users.view", "users.reset_2fa"]

    test "removes the link of a closed account and audits it", %{conn: conn, admin: admin} do
      account = linked_player()
      {:ok, account} = Accounts.soft_delete_account(account)
      {:ok, view, _} = live(conn, ~p"/admin/users/#{account.id}")

      html = view |> element("#discord-staff-unlink") |> render_click()
      assert html =~ "Discord link removed"
      assert view |> element("#discord-link-status") |> render() =~ "Not linked"
      assert Repo.get!(BezgelorDb.Schema.Account, account.id).discord_id == nil

      row =
        Repo.one!(
          from(l in AdminAuditLog,
            where: l.action == "user.discord_unlink" and l.target_id == ^account.id
          )
        )

      assert row.admin_account_id == admin.id
      assert row.details["discord_id"] == @discord_id
      refute has_element?(view, "#discord-staff-unlink")
    end

    test "is not offered when the account is not linked", %{conn: conn} do
      {:ok, view, _} = live(conn, ~p"/admin/users/#{player().id}")
      refute has_element?(view, "#discord-staff-unlink")
    end

    @tag permissions: ["users.view"]
    test "needs users.reset_2fa", %{conn: conn} do
      account = linked_player()
      {:ok, view, _} = live(conn, ~p"/admin/users/#{account.id}")
      refute has_element?(view, "#discord-staff-unlink")

      render_click(view, "discord_unlink", %{})
      assert Repo.get!(BezgelorDb.Schema.Account, account.id).discord_id == @discord_id
    end
  end

  describe "the character page" do
    test "shows the owner's Discord link", %{conn: conn} do
      c = character(linked_player())
      {:ok, view, _} = live(conn, ~p"/admin/characters/#{c.id}")
      line = view |> element("#discord-link-status") |> render()
      assert line =~ @discord_id
      assert line =~ "alice_on_discord"
    end

    test "says not linked", %{conn: conn} do
      c = character(player())
      {:ok, view, _} = live(conn, ~p"/admin/characters/#{c.id}")
      assert view |> element("#discord-link-status") |> render() =~ "Not linked"
    end
  end

  describe "the lookup by Discord id" do
    test "finds the linked account and its characters", %{conn: conn} do
      account = linked_player()
      c = character(account)
      _unrelated = character(player())

      {:ok, view, html} = live(conn, ~p"/admin/users?#{%{type: "discord", q: @discord_id}}")
      assert html =~ account.email
      assert has_element?(view, "#discord-lookup-characters")
      assert view |> element("#discord-lookup-characters") |> render() =~ c.name
    end

    test "an id nobody linked finds nothing", %{conn: conn} do
      _ = linked_player()

      {:ok, _view, html} =
        live(conn, ~p"/admin/users?#{%{type: "discord", q: "999999999999999999"}}")

      assert html =~ "No users found"
    end

    @tag permissions: ["server.view_logs"]
    test "needs users.view", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/admin"}}} =
               live(conn, ~p"/admin/users?#{%{type: "discord", q: @discord_id}}")
    end
  end

  describe "a rename requested on Discord" do
    defp rename_log(character) do
      Repo.one(
        from(l in AdminAuditLog,
          where: l.action == "character.rename" and l.target_id == ^character.id
        )
      )
    end

    test "from the linked Discord user is done and audited with the id", %{conn: conn} do
      c = character(linked_player())
      {:ok, view, _} = live(conn, ~p"/admin/characters/#{c.id}")
      render_click(view, "show_rename_modal", %{})

      new_name = "Rn#{System.unique_integer([:positive])}"

      html =
        render_submit(view, "rename", %{"name" => new_name, "discord_id" => " #{@discord_id} "})

      assert html =~ "renamed"
      assert Characters.get_character(c.id).name == new_name
      assert rename_log(c).details["requested_by_discord_id"] == @discord_id
    end

    test "from any other Discord user is refused", %{conn: conn} do
      c = character(linked_player())
      {:ok, view, _} = live(conn, ~p"/admin/characters/#{c.id}")
      render_click(view, "show_rename_modal", %{})

      html =
        render_submit(view, "rename", %{
          "name" => "Rn#{System.unique_integer([:positive])}",
          "discord_id" => @other_discord_id
        })

      assert html =~ "not the Discord account linked"
      assert Characters.get_character(c.id).name == c.name
      assert rename_log(c) == nil
    end

    test "for a character whose account is not linked is refused", %{conn: conn} do
      c = character(player())
      {:ok, view, _} = live(conn, ~p"/admin/characters/#{c.id}")
      render_click(view, "show_rename_modal", %{})

      html =
        render_submit(view, "rename", %{
          "name" => "Rn#{System.unique_integer([:positive])}",
          "discord_id" => @discord_id
        })

      assert html =~ "not the Discord account linked"
      assert Characters.get_character(c.id).name == c.name
    end

    test "without a Discord id is a plain staff rename, as before", %{conn: conn} do
      c = character(player())
      {:ok, view, _} = live(conn, ~p"/admin/characters/#{c.id}")
      render_click(view, "show_rename_modal", %{})

      new_name = "Rn#{System.unique_integer([:positive])}"
      render_submit(view, "rename", %{"name" => new_name, "discord_id" => ""})
      assert Characters.get_character(c.id).name == new_name
      refute Map.has_key?(rename_log(c).details, "requested_by_discord_id")
    end
  end
end
