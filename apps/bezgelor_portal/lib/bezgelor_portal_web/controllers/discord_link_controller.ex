defmodule BezgelorPortalWeb.DiscordLinkController do
  @moduledoc """
  The two requests of the Discord link that need the session (issue #2048,
  docs/design/discord-link.md); the settings page (`BezgelorPortalWeb.SettingsLive`) does the rest.

    * `POST /settings/discord/link` takes the token the settings page signs after a fresh password
      or two-factor code (salt `"discord_link_start"`, `{account_id, session_epoch}`, valid for
      60 seconds), keeps a new `state` and PKCE verifier in the session, encrypted and bound to the
      account, and sends the browser to Discord.
    * `GET /settings/discord/callback` is where Discord sends it back. The session's entry is
      taken out at once (one use), must be at most 10 minutes old, for this account, and carry the
      same `state`; only then is the code exchanged (`BezgelorPortal.Discord.fetch_user/2`) and the
      link stored (`BezgelorDb.Accounts.link_discord/3`, which refuses a Discord user linked to
      another account and applies the cooldown).

  Both are 404 when no Discord application is configured (`BezgelorPortal.Discord.configured?/0`).
  """
  use BezgelorPortalWeb, :controller

  alias BezgelorDb.Accounts
  alias BezgelorPortal.{Auth, Discord}

  require Logger

  @start_salt "discord_link_start"
  @session_salt "discord_link"
  @session_key :discord_link
  # Seconds from the fresh password or code to the POST that sends the browser to Discord
  @start_max_age 60
  # Seconds the player has on Discord's page before the link must be started again
  @flow_max_age 600

  @restart "The Discord link could not be checked. Start again from Settings."

  plug :require_configured
  plug :require_account

  @doc "The token the settings page puts in its hidden form after a fresh password or code."
  @spec start_token(BezgelorDb.Schema.Account.t()) :: String.t()
  def start_token(account),
    do:
      Phoenix.Token.sign(
        BezgelorPortalWeb.Endpoint,
        @start_salt,
        {account.id, Auth.session_epoch(account)}
      )

  def start(conn, %{"link_token" => token}) when is_binary(token) do
    account = conn.assigns.current_account
    epoch = Auth.session_epoch(account)

    case Phoenix.Token.verify(BezgelorPortalWeb.Endpoint, @start_salt, token,
           max_age: @start_max_age
         ) do
      {:ok, {account_id, ^epoch}} when account_id == account.id ->
        state = Discord.random_token()
        verifier = Discord.random_token()

        flow =
          Phoenix.Token.encrypt(BezgelorPortalWeb.Endpoint, @session_salt, %{
            account_id: account.id,
            state: state,
            verifier: verifier
          })

        conn
        |> put_session(@session_key, flow)
        |> redirect(external: Discord.authorize_url(state, verifier))

      _ ->
        refuse(conn, @restart)
    end
  end

  def start(conn, _params), do: refuse(conn, @restart)

  def callback(conn, params) do
    account = conn.assigns.current_account
    flow = get_session(conn, @session_key)
    conn = delete_session(conn, @session_key)

    with {:ok, %{account_id: account_id, state: state, verifier: verifier}}
         when account_id == account.id <- read_flow(flow),
         given when is_binary(given) <- params["state"],
         true <- Plug.Crypto.secure_compare(given, state) do
      finish(conn, account, params, verifier)
    else
      _ ->
        Logger.warning(
          "[Discord] link callback refused (no, stale or other state): account #{account.id}"
        )

        refuse(conn, @restart)
    end
  end

  defp read_flow(flow) when is_binary(flow),
    do:
      Phoenix.Token.decrypt(BezgelorPortalWeb.Endpoint, @session_salt, flow,
        max_age: @flow_max_age
      )

  defp read_flow(_), do: :error

  # The player cancelled on Discord's page (or Discord sent an error): nothing to exchange.
  defp finish(conn, _account, %{"error" => _}, _verifier),
    do: conn |> put_flash(:info, "Discord linking was cancelled.") |> redirect(to: ~p"/settings")

  defp finish(conn, account, %{"code" => code}, verifier) when is_binary(code) do
    case Discord.fetch_user(code, verifier) do
      {:ok, user} ->
        store(conn, account, user)

      {:error, reason} ->
        Logger.warning(
          "[Discord] link not confirmed for account #{account.id}: #{inspect(reason)}"
        )

        refuse(conn, "Discord did not confirm the link. Try again from Settings.")
    end
  end

  defp finish(conn, _account, _params, _verifier), do: refuse(conn, @restart)

  defp store(conn, account, user) do
    case Accounts.link_discord(account, user) do
      {:ok, linked} ->
        conn
        |> put_flash(
          :info,
          "Linked to Discord as #{linked.discord_username || linked.discord_id}."
        )
        |> redirect(to: ~p"/settings")

      {:error, :taken} ->
        refuse(conn, "This Discord account is already linked to another Bezgelor account.")

      {:error, :already_linked} ->
        refuse(conn, "This account is linked to another Discord account. Unlink it first.")

      {:error, {:cooldown, until}} ->
        refuse(
          conn,
          "This account or this Discord account was unlinked recently. A different link can be made after " <>
            Calendar.strftime(until, "%B %d, %Y %H:%M UTC") <> "."
        )

      {:error, :invalid_id} ->
        refuse(conn, "Discord did not confirm the link. Try again from Settings.")
    end
  end

  defp refuse(conn, message),
    do: conn |> put_flash(:error, message) |> redirect(to: ~p"/settings")

  defp require_configured(conn, _opts) do
    if Discord.configured?() do
      conn
    else
      conn
      |> put_status(:not_found)
      |> put_view(html: BezgelorPortalWeb.ErrorHTML)
      |> render("404.html")
      |> halt()
    end
  end

  defp require_account(conn, _opts) do
    if conn.assigns[:current_account] do
      conn
    else
      conn
      |> put_flash(:error, "You must be logged in to access this page.")
      |> redirect(to: ~p"/login")
      |> halt()
    end
  end
end
