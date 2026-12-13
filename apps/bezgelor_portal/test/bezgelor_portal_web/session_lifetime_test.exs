defmodule BezgelorPortalWeb.SessionLifetimeTest do
  @moduledoc """
  When a website session ends besides signing out: a password change on the settings page ends the
  account's other sessions (the browser that changed it gets a new one), a ban or suspension ends
  them all, and every session ends at the maximum age after its sign-in
  (`BezgelorPortal.Auth.session_max_age_seconds/0`).
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import Phoenix.LiveViewTest

  alias BezgelorCrypto.Password
  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorDb.Schema.Account
  alias BezgelorPortal.Auth

  @old "oldpassword1"
  @new "newpassword2"
  @day 86_400

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  defp verified do
    {:ok, account} =
      Accounts.create_account(
        "session#{System.unique_integer([:positive])}@example.invalid",
        @old
      )

    Repo.get!(Account, account.id)
  end

  defp reload(account), do: Repo.get!(Account, account.id)

  defp signed_in(account) do
    conn =
      post(build_conn(), "/auth/callback", %{"login_token" => Auth.login_token(reload(account))})

    assert get_session(conn, :current_account_id) == account.id
    conn
  end

  # A browser after a response: the session comes back from its cookie.
  defp works?(conn), do: dashboard?(recycle(conn))

  defp dashboard?(conn) do
    case get(conn, "/dashboard") do
      %{status: 200} ->
        true

      %{status: 302} = res ->
        if redirected_to(res) == "/login", do: false, else: flunk("redirected elsewhere")
    end
  end

  defp change_password(view) do
    render_submit(view, "change_password", %{
      "password_change" => %{
        "current_password" => @old,
        "new_password" => @new,
        "new_password_confirmation" => @new
      }
    })
  end

  defp session_at(account, signed_in_at) do
    init_test_session(build_conn(), %{current_account_id: account.id, signed_in_at: signed_in_at})
  end

  describe "a password change on the settings page" do
    test "ends the account's other sessions" do
      account = verified()
      changer = signed_in(account)
      other = signed_in(account)
      {:ok, view, _} = live(recycle(changer), ~p"/settings")

      change_password(view)

      assert Password.verify_password(
               account.email,
               @new,
               reload(account).salt,
               reload(account).verifier
             )

      refute works?(other)
    end

    test "gives the browser that changed it a new session" do
      account = verified()
      {:ok, view, _} = live(recycle(signed_in(account)), ~p"/settings")

      html = change_password(view)

      assert [_, token] = Regex.run(~r/name="login_token" value="([^"]+)"/, html)
      renewed = post(build_conn(), "/auth/callback", %{"login_token" => token})
      assert get_session(renewed, :current_account_id) == account.id
      assert works?(renewed)
    end

    test "leaves another account's sessions alone" do
      account = verified()
      bystander = signed_in(verified())
      {:ok, view, _} = live(recycle(signed_in(account)), ~p"/settings")

      change_password(view)

      assert works?(bystander)
    end
  end

  describe "a ban or suspension" do
    test "a ban ends a signed-in session" do
      account = verified()
      conn = signed_in(account)
      assert works?(conn)

      {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)

      refute works?(conn)
    end

    test "a timed suspension ends it too" do
      account = verified()
      conn = signed_in(account)

      {:ok, _} = Accounts.create_suspension(account, "Spam", 3)

      refute works?(conn)
    end

    test "a page left open stops at its next event" do
      account = verified()
      {:ok, view, _} = live(recycle(signed_in(account)), ~p"/settings")

      {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)

      assert {:error, {:redirect, %{to: "/login"}}} = change_password(view)

      assert Password.verify_password(
               account.email,
               @old,
               reload(account).salt,
               reload(account).verifier
             )
    end

    test "open_account/2 refuses a suspended account" do
      account = verified()
      assert Auth.open_account(account.id, Auth.session_epoch(account))

      {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)

      refute Auth.open_account(account.id, Auth.session_epoch(account))
    end
  end

  describe "the maximum age" do
    test "signing in records the time" do
      conn = signed_in(verified())
      at = get_session(conn, :signed_in_at)
      assert is_integer(at)
      assert abs(System.system_time(:second) - at) < 60
    end

    test "is 30 days unless configured" do
      assert Auth.session_max_age_seconds() == 30 * @day
    end

    test "a session older than the maximum age is refused" do
      account = verified()
      refute dashboard?(session_at(account, System.system_time(:second) - 31 * @day))
    end

    test "a session younger than the maximum age works" do
      account = verified()
      assert dashboard?(session_at(account, System.system_time(:second) - 29 * @day))
    end

    # The page opens inside the maximum age; the maximum is then lowered under the session's age, as
    # time passing would do.
    test "a page left open past the maximum age stops at its next event" do
      account = verified()

      {:ok, view, _} =
        live(session_at(account, System.system_time(:second) - 10 * @day), ~p"/settings")

      before = Application.fetch_env(:bezgelor_portal, :session_max_age_seconds)
      Application.put_env(:bezgelor_portal, :session_max_age_seconds, 5 * @day)

      on_exit(fn ->
        case before do
          {:ok, value} -> Application.put_env(:bezgelor_portal, :session_max_age_seconds, value)
          :error -> Application.delete_env(:bezgelor_portal, :session_max_age_seconds)
        end
      end)

      assert {:error, {:redirect, %{to: "/login"}}} = change_password(view)
    end

    test "a session from before sign-in times were recorded gets one and keeps working" do
      account = verified()

      conn =
        init_test_session(build_conn(), %{current_account_id: account.id}) |> get("/dashboard")

      assert html_response(conn, 200)
      assert is_integer(get_session(conn, :signed_in_at))
    end
  end
end
