defmodule BezgelorPortalWeb.PasswordResetController do
  @moduledoc """
  Forgotten passwords: the page that mails a link, and the page the link opens.

  Plain pages and forms (CSRF protected by the `:browser` pipeline), so the code and the new
  password travel only in a request body.

  * **Asking** answers the same, in the same time, whether or not the address has an account:
    the request only counts it against the limits (per client address and per email address),
    and the account is looked up and mailed from another process. Mail goes only to an account
    that could sign in (`Accounts.password_reset_eligibility/1`).
  * **Resetting** takes a code that is an hour old at most and works once
    (`Notifier.verify_password_reset_token/1`). It signs nobody in and leaves 2-Step
    Verification as it is; the account's website sessions and game sessions end
    (`Accounts.reset_password/2`).
  """
  use BezgelorPortalWeb, :controller

  require Logger

  alias BezgelorDb.Accounts
  alias BezgelorPortal.{Auth, Notifier, RateLimiter}
  alias BezgelorPortalWeb.ClientIp

  # The longest address a mail system takes; a longer one is nobody's and is not counted.
  @max_email_bytes 254

  plug :keep_private

  @doc "GET /forgot-password"
  def request_form(conn, _params), do: render(conn, :request, page_title: "Forgot your password?")

  @doc "POST /forgot-password"
  def request(conn, params) do
    email = email_param(params)
    ip = ClientIp.rate_limit_key(%{address: conn.remote_ip}, conn.req_headers)

    # The client's limit first, so a refused client does not use up an address's allowance.
    with :ok <- RateLimiter.check_password_reset_ip(ip),
         :ok <- check_address(email) do
      send_link(email)
      render(conn, :sent, page_title: "Check your email")
    else
      {:error, :rate_limited} ->
        conn
        |> put_status(:too_many_requests)
        |> render(:limited, page_title: "Too many requests")
    end
  end

  @doc "GET /reset-password. The page reads the code from the part of the address after #."
  def new(conn, _params), do: reset_form(conn, "", nil)

  @doc "POST /reset-password"
  def create(conn, %{"token" => token} = params) when is_binary(token) do
    case Notifier.verify_password_reset_token(token) do
      {:ok, account} -> set_password(conn, account, token, params)
      {:error, _reason} -> dead_link(conn)
    end
  end

  def create(conn, _params), do: dead_link(conn)

  defp set_password(conn, account, token, params) do
    password = string_param(params, "password")

    if password == string_param(params, "password_confirmation") do
      case Accounts.reset_password(account, password) do
        {:ok, account} ->
          changed(conn, account)

        {:error, %Ecto.Changeset{errors: errors}} ->
          {text, _} = Keyword.fetch!(errors, :password)
          reset_form(conn, token, "The password " <> text <> ".")

        {:error, _stale_or_ineligible} ->
          dead_link(conn)
      end
    else
      reset_form(conn, token, "The two passwords do not match.")
    end
  end

  # Nobody is signed in: the next sign-in asks for the password and, if on, the second factor.
  defp changed(conn, account) do
    Auth.end_sessions(account)
    # Tries with the forgotten password do not stand in the way of the new one.
    ip = ClientIp.from_connect_info(%{address: conn.remote_ip}, conn.req_headers)
    RateLimiter.clear_sign_in(account.email, ip)
    Logger.info("[PasswordReset] password changed for account #{account.id}")

    conn
    |> put_flash(
      :info,
      "Your password is changed. Sign in with it here and in the game. 2-Step Verification, if it is on, is asked for as before."
    )
    |> redirect(to: ~p"/login")
  end

  defp reset_form(conn, token, error) do
    render(conn, :new,
      page_title: "Choose a new password",
      token: token,
      error: error,
      max_length: Accounts.max_password_length()
    )
  end

  defp dead_link(conn), do: render(conn, :dead, page_title: "This link does not work")

  # Neither kept by the browser nor named to another site.
  defp keep_private(conn, _opts) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("referrer-policy", "no-referrer")
  end

  defp email_param(%{"reset" => %{"email" => email}})
       when is_binary(email) and byte_size(email) <= @max_email_bytes do
    if String.valid?(email), do: email |> String.trim() |> String.downcase(), else: ""
  end

  defp email_param(_), do: ""

  defp string_param(%{"reset" => %{} = reset}, key) do
    case reset[key] do
      value when is_binary(value) -> value
      _ -> ""
    end
  end

  defp string_param(_, _), do: ""

  defp check_address(""), do: :ok
  defp check_address(email), do: RateLimiter.check_password_reset(email)

  defp send_link(""), do: :ok

  # A process of its own, so the answer takes the same time with and without an account. A
  # failure is logged by its kind only: its contents can hold the message and so the link.
  defp send_link(email) do
    Task.start(fn ->
      try do
        mail_link(Accounts.get_by_email(email))
      catch
        kind, reason ->
          what = if is_exception(reason), do: inspect(reason.__struct__), else: inspect(kind)
          Logger.warning("[PasswordReset] sending a link failed: #{what}")
      end
    end)

    :ok
  end

  defp mail_link(nil), do: :ok

  defp mail_link(account) do
    with :ok <- Accounts.password_reset_eligibility(account),
         {:ok, _} <- Notifier.deliver_password_reset_email(account) do
      Logger.info("[PasswordReset] link sent for account #{account.id}")
    else
      {:error, reason} when is_atom(reason) ->
        Logger.info("[PasswordReset] no link for account #{account.id}: #{reason}")

      {:error, _} ->
        Logger.warning("[PasswordReset] mail not accepted for account #{account.id}")
    end
  end
end
