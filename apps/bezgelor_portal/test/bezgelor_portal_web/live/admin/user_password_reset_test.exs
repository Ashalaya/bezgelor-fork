defmodule BezgelorPortalWeb.Admin.UserPasswordResetTest do
  @moduledoc """
  The reset button on an account's admin page mails a link that opens a working page, and says
  so when the account is one a reset is not offered to.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data
  @moduletag permissions: ["users.view", "users.reset_password"]

  import Ecto.Query

  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorDb.Schema.AdminAuditLog
  alias Swoosh.Adapters.Local.Storage.Memory, as: Mailbox

  setup do
    Mailbox.delete_all()
    :ok
  end

  defp player do
    {:ok, account} =
      Accounts.create_account(
        "player#{System.unique_integer([:positive])}@test.local",
        "password123"
      )

    account
  end

  defp audits(user),
    do:
      Repo.all(
        from(l in AdminAuditLog,
          where: l.action == "user.reset_password" and l.target_id == ^user.id
        )
      )

  test "the mailed link opens the reset page and sets the password", %{conn: conn} do
    user = player()
    {:ok, view, _} = live(conn, ~p"/admin/users/#{user.id}")
    assert render_click(view, "reset_password", %{}) =~ "Password reset email sent"
    assert [_] = audits(user)

    assert [mail] = Enum.filter(Mailbox.all(), &(&1.to == [{"", user.email}]))

    [_, path, token] =
      Regex.run(~r{https?://[^/\s]+(/reset-password)#([A-Za-z0-9_.\-]+)}, mail.text_body)

    assert build_conn() |> get(path) |> html_response(200) =~ ~s(name="reset[password]")

    post(build_conn(), path, %{
      "token" => token,
      "reset" => %{"password" => "brandnewpass", "password_confirmation" => "brandnewpass"}
    })

    assert {:ok, _} = BezgelorPortal.Auth.authenticate(user.email, "brandnewpass")
  end

  test "nothing is sent to an account that cannot sign in", %{conn: conn} do
    user = player()
    {:ok, _} = Accounts.create_suspension(user, "test", nil)

    {:ok, view, _} = live(conn, ~p"/admin/users/#{user.id}")
    assert render_click(view, "reset_password", %{}) =~ "Not sent: the account is banned"
    assert Mailbox.all() == []
    assert audits(user) == []
  end

  # The test client does not act on the disconnect: as a socket the broadcast does not reach.
  test "a staff page left open across the staff member's own reset acts no more", %{
    conn: conn,
    admin: admin
  } do
    user = player()
    {:ok, view, _} = live(conn, ~p"/admin/users/#{user.id}")
    {:ok, _} = Accounts.reset_password(Accounts.get_by_id(admin.id), "brandnewpass")

    assert {:error, {:redirect, %{to: "/login"}}} = render_click(view, "reset_password", %{})
    assert Mailbox.all() == []
    assert audits(user) == []
  end
end
