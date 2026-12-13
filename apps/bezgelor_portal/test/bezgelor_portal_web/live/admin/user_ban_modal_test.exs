defmodule BezgelorPortalWeb.Admin.UserBanModalTest do
  @moduledoc """
  The admin pop-ups open (and close) from the page. The dialog is opened by the
  server render, not by a client JS call: `JS.exec("showModal()")` runs the
  commands stored in an attribute of that name and never opens a dialog.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data
  @moduletag permissions: ["users.view", "users.ban"]

  alias BezgelorDb.Accounts

  defp account do
    {:ok, account} =
      Accounts.create_account("modal#{System.unique_integer([:positive])}@test.local", "password")

    account
  end

  test "clicking Ban/Suspend renders the ban dialog open", %{conn: conn} do
    account = account()
    {:ok, view, _html} = live(conn, ~p"/admin/users/#{account.id}")

    refute has_element?(view, "#ban-modal")

    view |> element("button", "Ban/Suspend") |> render_click()

    assert has_element?(view, "dialog#ban-modal[open]")
    assert has_element?(view, "dialog#ban-modal.modal-open")
  end

  test "Cancel, the close button and the backdrop close it", %{conn: conn} do
    account = account()
    {:ok, view, _html} = live(conn, ~p"/admin/users/#{account.id}")

    for selector <- [
          "#ban-modal button",
          "#ban-modal button[aria-label=close]",
          "#ban-modal .modal-backdrop button"
        ] do
      view |> element("button", "Ban/Suspend") |> render_click()
      assert has_element?(view, "dialog#ban-modal[open]")

      view |> element(selector, close_text(selector)) |> render_click()
      refute has_element?(view, "#ban-modal")
    end
  end

  test "submitting the ban form creates the suspension and closes it", %{conn: conn} do
    account = account()
    {:ok, view, _html} = live(conn, ~p"/admin/users/#{account.id}")

    view |> element("button", "Ban/Suspend") |> render_click()
    assert has_element?(view, "dialog#ban-modal[open]")

    view
    |> form("#ban-modal form[phx-submit=ban_account]", %{
      "reason" => "Cheating",
      "duration" => "7"
    })
    |> render_submit()

    assert Accounts.get_active_suspension(account)
    refute has_element?(view, "#ban-modal")
  end

  defp close_text("#ban-modal button"), do: "Cancel"
  defp close_text(_), do: nil
end
