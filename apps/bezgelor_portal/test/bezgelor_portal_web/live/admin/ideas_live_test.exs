defmodule BezgelorPortalWeb.Admin.IdeasLiveTest do
  @moduledoc """
  The staff list of players' suggestions (`/admin/ideas`, `ideas.view`; changing a status needs
  `ideas.review` and is audited). docs/design/player-commands.md.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  import Ecto.Query

  alias BezgelorDb.{PlayerIdeas, Repo}
  alias BezgelorDb.Authorization.{Registry, Rules}
  alias BezgelorDb.Schema.AdminAuditLog

  @moduletag permissions: ["ideas.view"]

  defp idea(account_id, text, minutes \\ 0) do
    {:ok, idea} =
      PlayerIdeas.create(%{
        account_id: account_id,
        character_name: "Suggester",
        text: text,
        world_id: 426,
        zone_id: 647,
        server_build: "1.1.6 (abc1234)",
        inserted_at: DateTime.add(~U[2026-12-08 12:00:00.000000Z], minutes, :minute)
      })

    idea
  end

  defp ids(html) do
    Regex.scan(~r/id="idea-(\d+)"/, html) |> Enum.map(fn [_, id] -> String.to_integer(id) end)
  end

  defp change_status(view, idea, status) do
    view |> form("#idea-status-#{idea.id}", %{"status" => status}) |> render_change()
  end

  test "needs ideas.view" do
    conn =
      Phoenix.ConnTest.init_test_session(build_conn(), %{
        current_account_id: admin_account(["bugs.view"]).id
      })

    assert {:error, {:redirect, %{to: "/admin"}}} = live(conn, ~p"/admin/ideas")
  end

  test "lists ideas newest first, with where they came from and the text escaped", %{
    conn: conn,
    admin: admin
  } do
    old = idea(admin.id, "older", 0)
    new = idea(admin.id, "<script>alert(1)</script> newer", 5)

    {:ok, view, html} = live(conn, ~p"/admin/ideas")

    assert ids(html) == [new.id, old.id]
    assert has_element?(view, "#idea-#{old.id}", "Suggester")
    assert has_element?(view, "#idea-#{old.id}", "1.1.6 (abc1234)")
    assert has_element?(view, "#idea-#{old.id}", "647")
    refute html =~ "<script>alert(1)</script>"
    assert html =~ "&lt;script&gt;alert(1)&lt;/script&gt;"
  end

  test "filters by status", %{conn: conn, admin: admin} do
    a = idea(admin.id, "a")
    {:ok, b} = PlayerIdeas.set_status(idea(admin.id, "b"), "planned")

    {:ok, view, _} = live(conn, ~p"/admin/ideas")
    view |> form("#idea-filter", %{"status" => "planned"}) |> render_change()

    assert_patch(view, ~p"/admin/ideas?#{%{status: "planned"}}")
    refute has_element?(view, "#idea-#{a.id}")
    assert has_element?(view, "#idea-#{b.id}")
  end

  test "pages by 50", %{conn: conn, admin: admin} do
    all = for i <- 1..51, do: idea(admin.id, "n#{i}", i)

    {:ok, _, first} = live(conn, ~p"/admin/ideas")
    assert length(ids(first)) == 50

    {:ok, _, second} = live(conn, ~p"/admin/ideas?#{%{page: 2}}")
    assert ids(second) == [hd(all).id]
  end

  test "without ideas.review the status is shown but cannot be changed", %{
    conn: conn,
    admin: admin
  } do
    i = idea(admin.id, "a")
    {:ok, view, _} = live(conn, ~p"/admin/ideas")

    assert has_element?(view, "#idea-#{i.id}", "new")
    refute has_element?(view, "#idea-status-#{i.id}")

    # A forged event is refused too.
    render_hook(view, "set_status", %{"idea_id" => "#{i.id}", "status" => "done"})
    assert PlayerIdeas.get(i.id).status == "new"
  end

  describe "with ideas.review" do
    @describetag permissions: ["ideas.view", "ideas.review"]

    test "changes the status and audits it", %{conn: conn, admin: admin} do
      i = idea(admin.id, "a")
      {:ok, view, _} = live(conn, ~p"/admin/ideas")

      change_status(view, i, "considering")

      assert PlayerIdeas.get(i.id).status == "considering"

      audit =
        Repo.one(
          from(a in AdminAuditLog, where: a.action == "ideas.set_status" and a.target_id == ^i.id)
        )

      assert audit.admin_account_id == admin.id
      assert audit.details["from"] == "new"
      assert audit.details["to"] == "considering"
    end

    test "an unknown status or idea changes nothing", %{conn: conn, admin: admin} do
      i = idea(admin.id, "a")
      {:ok, view, _} = live(conn, ~p"/admin/ideas")

      render_hook(view, "set_status", %{"idea_id" => "#{i.id}", "status" => "bogus"})
      render_hook(view, "set_status", %{"idea_id" => "999999999", "status" => "done"})
      render_hook(view, "set_status", %{"idea_id" => "x", "status" => "done"})

      assert PlayerIdeas.get(i.id).status == "new"
    end
  end

  test "which roles hold the two keys" do
    holders = fn key ->
      permission = Registry.fetch!(key)

      for %{name: name, rule: rule} <- Rules.builtin(),
          Rules.base_match?(rule, permission) or rule["all"] == true,
          do: name
    end

    staff = ["Admin", "Game Master", "Moderator", "Senior GM", "Super Admin"]
    assert Enum.sort(holders.("ideas.view")) == staff
    assert Enum.sort(holders.("ideas.review")) == staff
  end
end
