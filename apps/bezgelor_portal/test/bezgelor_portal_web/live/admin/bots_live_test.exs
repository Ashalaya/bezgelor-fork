defmodule BezgelorPortalWeb.Admin.BotsLiveTest do
  @moduledoc "Admin, Player Bots: the switch, the bots in the world and the tokens. What happens to the bots is tested in bezgelor_bots."
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data
  @moduletag permissions: ["bots.manage"]

  import Ecto.Query

  alias BezgelorDb.{Accounts, BotTokens, Repo}
  alias BezgelorDb.Schema.AdminAuditLog

  defp actions, do: Repo.all(from(l in AdminAuditLog, select: l.action))

  # A body as the manager knows it: what the page shows, without a world.
  defp bot_online(id, owner) do
    pid = spawn(fn -> Process.sleep(:infinity) end)
    on_exit(fn -> Process.exit(pid, :kill) end)

    bot = %{
      pid: pid,
      name: "Brenis Ashford",
      owner: owner,
      token: 1,
      tier: "hot",
      near: true,
      world: 426
    }

    :sys.replace_state(BezgelorBots.Manager, &put_in(&1.online[id], bot))
  end

  test "a server without bots says so, and the switch does nothing", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/admin/bots")
    assert html =~ "This server runs without bots"
    refute has_element?(view, "#switch-off")
    assert render_hook(view, "switch", %{"to" => "off"}) =~ "runs without bots"
    assert actions() == []
  end

  describe "on a server with bots" do
    setup do
      for child <- BezgelorBots.Application.core(), do: start_supervised!(child)
      :ok
    end

    test "who is in the world, and for whom", %{conn: conn, admin: admin} do
      bot_online(77, admin.id)
      {:ok, _view, html} = live(conn, ~p"/admin/bots")
      assert html =~ "Brenis Ashford"
      assert html =~ "/admin/users/#{admin.id}"
      assert html =~ "1 of 600 bots, of 1 owners"
    end

    test "switching off and on again", %{conn: conn} do
      {:ok, view, _} = live(conn, ~p"/admin/bots")
      assert view |> element("#switch-off") |> render_click() =~ "Bots are switched off"
      assert BezgelorBots.status().on == false
      view |> element("#switch-on") |> render_click()
      assert BezgelorBots.status().on
      assert Enum.sort(actions()) == ["bots.switch_off", "bots.switch_on"]
    end
  end

  test "staff revoke any token, and it is logged", %{conn: conn} do
    {:ok, owner} =
      Accounts.create_account("owner#{System.unique_integer([:positive])}@test.local", "password")

    {:ok, row, token} = BotTokens.issue(owner.id, BezgelorCore.Realm.id(), "their hunter")
    {:ok, view, html} = live(conn, ~p"/admin/bots")
    assert html =~ "their hunter"
    view |> element("#tokens button[phx-value-id='#{row.id}']") |> render_click()
    assert :error = BotTokens.verify(token, BezgelorCore.Realm.id())
    assert actions() == ["bots.revoke_token"]
  end

  @tag permissions: ["server.view_logs"]
  test "not without the permission", %{conn: conn} do
    assert {:error, {:redirect, _}} = live(conn, ~p"/admin/bots")
  end
end
