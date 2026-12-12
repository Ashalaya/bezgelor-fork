defmodule BezgelorPortalWeb.EmailChangeController do
  @moduledoc """
  Confirming a new email address, from the link mailed to it.

  Opening the link changes nothing: the page asks for the account's current password, which is
  needed to remake the SRP6 salt and verifier for the new address (`Accounts.change_email/3`).
  The link works once, for 24 hours (`Notifier.verify_email_change_token/1`), wrong passwords
  are limited per account, and nobody is signed in: sessions end as after a password reset.
  """
  use BezgelorPortalWeb, :controller

  require Logger

  alias BezgelorDb.Accounts
  alias BezgelorPortal.{Auth, Notifier, RateLimiter}

  plug :keep_private

  @doc "GET /verify-email-change/:token"
  def show(conn, %{"token" => token}) do
    case Notifier.verify_email_change_token(token) do
      {:ok, {_account, new_email}} -> form(conn, token, new_email, nil)
      {:error, _reason} -> dead_link(conn)
    end
  end

  @doc "POST /verify-email-change/:token"
  def confirm(conn, %{"token" => token} = params) do
    case Notifier.verify_email_change_token(token) do
      {:ok, {account, new_email}} ->
        case RateLimiter.check_email_change_password(account.id) do
          :ok -> change(conn, account, token, new_email, password_param(params))
          {:error, :rate_limited} -> limited(conn)
        end

      {:error, _reason} ->
        dead_link(conn)
    end
  end

  defp change(conn, account, token, new_email, password) do
    case Accounts.change_email(account, new_email, password) do
      {:ok, account} ->
        Auth.end_sessions(account)
        Logger.info("[EmailChange] address changed for account #{account.id}")

        conn
        |> put_flash(
          :info,
          "Your email address is changed. Sign in with the new address and the same password, here and in the game."
        )
        |> redirect(to: ~p"/login")

      {:error, :wrong_password} ->
        Logger.info("[EmailChange] wrong password for account #{account.id}")

        form(
          conn,
          token,
          new_email,
          "That is not the current password. If you do not know it, reset it first, then ask for the change again."
        )

      {:error, %Ecto.Changeset{}} ->
        form(conn, token, new_email, "That address is already in use or cannot be used.")

      {:error, _stale_or_ineligible} ->
        dead_link(conn)
    end
  end

  defp form(conn, token, new_email, error) do
    render(conn, :confirm,
      page_title: "Confirm your new email address",
      token: token,
      new_email: new_email,
      error: error
    )
  end

  defp limited(conn) do
    conn
    |> put_status(:too_many_requests)
    |> render(:limited, page_title: "Too many attempts")
  end

  defp dead_link(conn), do: render(conn, :dead, page_title: "This link does not work")

  # The address of this page holds the code: neither kept nor named to another site.
  defp keep_private(conn, _opts) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("referrer-policy", "no-referrer")
  end

  defp password_param(%{"confirm" => %{"password" => password}}) when is_binary(password),
    do: password

  defp password_param(_), do: ""
end
