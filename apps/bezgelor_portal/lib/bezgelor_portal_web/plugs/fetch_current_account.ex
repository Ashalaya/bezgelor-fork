defmodule BezgelorPortalWeb.Plugs.FetchCurrentAccount do
  @moduledoc """
  Plug that fetches the current account from the session.

  This plug should be added to the browser pipeline to make the
  current account available in all requests (if logged in).

  ## Usage

  In your router:

      pipeline :browser do
        ...
        plug BezgelorPortalWeb.Plugs.FetchCurrentAccount
      end

  ## Behavior

  - Fetches the account from session if present
  - Sets `conn.assigns.current_account` (nil if not logged in)
  - Does NOT redirect - LiveViews use `BezgelorPortalWeb.Live.Hooks` (:require_auth, :require_admin)
  """

  import Plug.Conn

  alias BezgelorPortal.Auth

  def init(opts), do: opts

  def call(conn, _opts) do
    account = Auth.get_current_account(conn)

    conn
    |> end_refused(account)
    |> name_live_socket(account)
    |> date_sign_in(account)
    |> assign(:current_account, account)
  end

  # A session whose account is now banned, suspended or closed is signed out at its next page, and
  # the sign-in page says why (BezgelorPortal.Auth.end_refused_session/2).
  defp end_refused(conn, nil) do
    case Auth.account_refusal(Auth.get_current_account_id(conn)) do
      nil -> conn
      refusal -> Auth.end_refused_session(conn, refusal)
    end
  end

  defp end_refused(conn, _account), do: conn

  # A session signed in before sign-in times were recorded: its maximum age counts from now
  # (BezgelorPortal.Auth.session_max_age_seconds/0).
  defp date_sign_in(conn, nil), do: conn

  defp date_sign_in(conn, _account) do
    if get_session(conn, Auth.signed_in_key()),
      do: conn,
      else: put_session(conn, Auth.signed_in_key(), System.system_time(:second))
  end

  # A session signed in before this was set: named now, so a password reset can disconnect it.
  defp name_live_socket(conn, nil), do: conn

  defp name_live_socket(conn, account) do
    if get_session(conn, :live_socket_id),
      do: conn,
      else: put_session(conn, :live_socket_id, Auth.live_socket_id(account.id))
  end
end
