defmodule BezgelorPortalWeb.LoginLive do
  @moduledoc """
  LiveView for user authentication.

  Handles login form submission and displays appropriate error messages
  for invalid credentials, banned accounts, suspended accounts and accounts
  whose email address is not verified yet.

  An account cannot sign in until its email address is verified. The page then
  offers to send the verification email again: rate limited per address
  (`BezgelorPortal.RateLimiter.check_verification_resend/1`), and the reply is
  the same whether or not the address belongs to an account, so the form tells
  nothing about which addresses are registered.

  If TOTP is enabled on the account, redirects to TOTP verification after
  password authentication.

  Password attempts are limited per client and per address
  (`BezgelorPortal.RateLimiter.check_sign_in/2`); a refused attempt checks no
  password and is logged.
  """
  use BezgelorPortalWeb, :live_view

  require Logger

  alias BezgelorDb.Accounts
  alias BezgelorPortal.{Auth, Notifier, RateLimiter, TOTP}
  alias BezgelorPortalWeb.ClientIp

  @limited "Too many sign-in attempts. Wait 15 minutes, then try again. If you have forgotten your " <>
             "password, you can reset it by email."

  @not_verified "This email address is not verified yet. Open the email we sent when you created the " <>
                  "account and click the link in it, then sign in. If you cannot find the email, send it again below."

  @resend_sent "If this address belongs to an account that is waiting for verification, we have sent a new " <>
                 "verification email to it. Click the link in it within 24 hours, then sign in."

  @resend_limited "Too many verification emails were requested for this address. Please try again later."

  @doc false
  def not_verified_message, do: @not_verified
  @doc false
  def resend_sent_message, do: @resend_sent
  @doc false
  def resend_limited_message, do: @resend_limited

  def mount(_params, session, socket) do
    # Check if already logged in (session is a map in LiveView, not a Plug.Conn)
    if BezgelorPortal.Auth.session_account_exists?(session) do
      {:ok, push_navigate(socket, to: ~p"/dashboard")}
    else
      form = to_form(%{"email" => "", "password" => ""}, as: :login)

      {:ok,
       assign(socket,
         client_ip: ClientIp.from_socket(socket),
         form: form,
         error: nil,
         error_help: false,
         page_title: "Sign in",
         show_resend: false,
         resend_form: resend_form(""),
         resend_notice: nil,
         resend_error: nil,
         callback_token: nil
       )
       |> assign_refusal(Phoenix.Flash.get(socket.assigns.flash, :account_refused))}
    end
  end

  def render(assigns) do
    ~H"""
    <h2 class="card-title text-2xl justify-center mb-6">Sign In</h2>

    <.form method="post" for={@form} phx-submit="login" class="space-y-4">
      <.input
        field={@form[:email]}
        type="email"
        label="Email"
        placeholder="you@example.com"
        required
        autocomplete="email"
      />

      <.input
        field={@form[:password]}
        type="password"
        label="Password"
        placeholder="Enter your password"
        required
        autocomplete="current-password"
      />

      <div :if={@error} class="alert alert-error" id="login-error">
        <.icon name="hero-exclamation-circle" class="size-5" />
        <span>
          {@error}
          <span :if={@error_help} id="login-error-help">
            Questions? Email
            <a href={"mailto:" <> BezgelorPortalWeb.Community.contact_email()} class="link">
              {BezgelorPortalWeb.Community.contact_email()}</a>.
          </span>
        </span>
      </div>

      <div class="form-control mt-6">
        <.button type="submit" variant="primary" class="w-full">
          Sign In
        </.button>
      </div>
    </.form>

    <%!-- The sign-in finishes with a POST of a short-lived token (never a URL), see AuthController. --%>
    <.form
      for={%{}}
      id="login-callback"
      action={~p"/auth/callback"}
      method="post"
      phx-trigger-action={@callback_token != nil}
      class="hidden"
    >
      <input :if={@callback_token} type="hidden" name="login_token" value={@callback_token} />
    </.form>

    <div :if={@show_resend} id="resend-verification" class="mt-6 space-y-3">
      <h3 class="font-semibold">Send the verification email again</h3>
      <.form
        method="post"
        for={@resend_form}
        id="resend-verification-form"
        phx-submit="resend_verification"
        class="space-y-3"
      >
        <.input
          field={@resend_form[:email]}
          type="email"
          label="Email"
          placeholder="you@example.com"
          required
          autocomplete="email"
        />
        <div :if={@resend_notice} class="alert alert-success" id="resend-notice">
          <.icon name="hero-envelope" class="size-5" />
          <span>{@resend_notice}</span>
        </div>
        <div :if={@resend_error} class="alert alert-error" id="resend-error">
          <.icon name="hero-exclamation-circle" class="size-5" />
          <span>{@resend_error}</span>
        </div>
        <.button type="submit" class="w-full">Send the verification email again</.button>
      </.form>
    </div>

    <div class="divider">OR</div>

    <p class="text-center text-sm text-base-content/70">
      Don't have an account? <.link href="/register" class="link link-primary">Create one</.link>
    </p>
    <p
      :if={!@show_resend}
      id="resend-verification-link"
      class="text-center text-sm text-base-content/70 mt-2"
    >
      New accounts must verify their email address before signing in.
      <button type="button" phx-click="show_resend" class="link link-primary">
        Send the verification email again
      </button>
    </p>
    <p id="forgot-password" class="text-center text-sm text-base-content/70 mt-2">
      Forgot your password?
      <.link href={~p"/forgot-password"} class="link link-primary">Reset it by email</.link>.
      No access to that address? Ask via
      <BezgelorPortalWeb.SiteComponents.contact_links class="link link-primary" bug={false} />.
    </p>
    """
  end

  # Limited per client and address (RateLimiter.check_sign_in/2), checked before the password. The
  # limit is per client so that a guesser cannot lock the owner out: the game login's per-account
  # count (BezgelorAuth.LoginThrottle) is not shared with the website.
  def handle_event("login", %{"login" => %{"email" => email, "password" => password}}, socket) do
    socket = assign(socket, error_help: false)

    case RateLimiter.check_sign_in(email, socket.assigns.client_ip) do
      :ok ->
        sign_in(email, password, socket)

      {:error, :rate_limited} ->
        log_refusal(email, socket.assigns.client_ip)
        {:noreply, assign(socket, error: @limited)}
    end
  end

  def handle_event("show_resend", _params, socket) do
    {:noreply, assign(socket, show_resend: true, resend_notice: nil, resend_error: nil)}
  end

  def handle_event("resend_verification", %{"resend" => %{"email" => email}}, socket) do
    email = String.trim(email)
    socket = assign(socket, show_resend: true, resend_form: resend_form(email))

    # The limit is counted for every address, registered or not, before anything is
    # looked up, and the reply never depends on the account: the form must not tell
    # which addresses are registered.
    case RateLimiter.check_verification_resend(email) do
      :ok ->
        maybe_send_verification(email)
        {:noreply, assign(socket, resend_notice: @resend_sent, resend_error: nil)}

      {:error, :rate_limited} ->
        {:noreply, assign(socket, resend_notice: nil, resend_error: @resend_limited)}
    end
  end

  # Names the account when the address has one; never the address typed.
  defp log_refusal(email, ip) do
    who =
      case Accounts.get_by_email(String.trim(email)) do
        nil -> "an address with no account"
        account -> "account #{account.id}"
      end

    Logger.warning("[SignIn] refused, too many attempts: #{who}, from #{ip}")
  end

  defp sign_in(email, password, socket) do
    case Auth.authenticate(email, password) do
      {:ok, account} ->
        RateLimiter.clear_sign_in(email, socket.assigns.client_ip)

        # Check if TOTP is enabled
        if TOTP.enabled?(account) do
          # Redirect to TOTP verification page
          # We pass a token that will be verified on the other side
          {:noreply,
           socket
           |> push_navigate(
             to: ~p"/auth/totp-verify?pending=#{Auth.totp_pending_token(account)}"
           )}
        else
          # No TOTP - finish the sign-in with a POST of the token (see the login-callback form)
          {:noreply, assign(socket, callback_token: Auth.login_token(account))}
        end

      {:error, :invalid_credentials} ->
        {:noreply, assign(socket, error: "Invalid email or password.")}

      {:error, :account_closed} ->
        {:noreply, assign_refusal(socket, :closed)}

      {:error, :account_banned} ->
        {:noreply, assign_refusal(socket, :banned)}

      {:error, {:account_suspended, days}} ->
        {:noreply, assign_refusal(socket, {:suspended, days})}

      {:error, :email_not_verified} ->
        {:noreply,
         assign(socket,
           error: @not_verified,
           show_resend: true,
           resend_form: resend_form(email),
           resend_notice: nil,
           resend_error: nil
         )}
    end
  end

  # The message for an account that cannot sign in because of its state, at sign-in or when a
  # session ends for it (flash `:account_refused`, BezgelorPortal.Auth.end_refused_session/2). A
  # banned or suspended account also gets the support address.
  defp assign_refusal(socket, :closed), do: assign(socket, error: "This account is closed.", error_help: false)

  defp assign_refusal(socket, :banned),
    do: assign(socket, error: "This account has been permanently banned.", error_help: true)

  defp assign_refusal(socket, {:suspended, days}) do
    days_text = if days < 1, do: "less than a day", else: "#{Float.round(days * 1.0, 1)} days"
    assign(socket, error: "This account is suspended. Time remaining: #{days_text}.", error_help: true)
  end

  defp assign_refusal(socket, _other), do: socket

  # Sends only to an account that exists, is not deleted and is not verified yet. The mail
  # goes out from a separate process, so the reply takes the same time either way.
  defp maybe_send_verification(""), do: :ok

  defp maybe_send_verification(email) do
    case Accounts.get_by_email(email) do
      %{email_verified_at: nil, deleted_at: nil} = account ->
        Task.start(fn ->
          case Notifier.deliver_verification_email(account) do
            {:ok, _} ->
              :ok

            {:error, reason} ->
              Logger.warning("verification email resend failed: #{inspect(reason)}",
                account_id: account.id
              )
          end
        end)

        :ok

      _ ->
        :ok
    end
  end

  defp resend_form(email), do: to_form(%{"email" => email}, as: :resend)
end
