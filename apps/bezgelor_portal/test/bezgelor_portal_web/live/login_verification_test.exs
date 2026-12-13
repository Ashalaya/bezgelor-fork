defmodule BezgelorPortalWeb.LoginVerificationTest do
  @moduledoc """
  Signing in on the website needs a verified email address. A new account (portal sign-up,
  `Accounts.register_account/2`) is refused until the link in its verification email is clicked;
  the sign-in page says so and can send the verification email again. The resend is rate limited
  per address and answers the same whether or not the address is registered.
  """

  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database

  import Phoenix.LiveViewTest

  alias BezgelorCrypto.Totp
  alias BezgelorDb.{Accounts, TwoFactor}
  alias BezgelorPortalWeb.LoginLive
  alias Swoosh.Adapters.Local.Storage.Memory, as: Mailbox

  @password "hunter22hunter"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    Mailbox.delete_all()
    # Sign-in is limited per client and every test here comes from one: leave none of it used.
    Hammer.delete_buckets("login:127.0.0.1")
    on_exit(fn -> Hammer.delete_buckets("login:127.0.0.1") end)
    :ok
  end

  defp email(prefix), do: "#{prefix}#{System.unique_integer([:positive])}@example.invalid"

  defp unverified do
    {:ok, account} = Accounts.register_account(email("unverified"), @password)
    account
  end

  defp verified do
    {:ok, account} = Accounts.create_account(email("verified"), @password)
    account
  end

  defp login(email, password \\ @password) do
    {:ok, view, _html} = live(build_conn(), ~p"/login")
    html = render_submit(view, "login", %{"login" => %{"email" => email, "password" => password}})
    {view, html}
  end

  defp resend(view, email),
    do: render_submit(view, "resend_verification", %{"resend" => %{"email" => email}})

  defp mails_to(address), do: Enum.filter(Mailbox.all(), &(&1.to == [{"", address}]))

  # The resend mail goes out from its own process: wait for it.
  defp wait_for_mail(address, tries \\ 50) do
    case mails_to(address) do
      [] when tries > 0 ->
        Process.sleep(20)
        wait_for_mail(address, tries - 1)

      mails ->
        mails
    end
  end

  # Text as it appears in the rendered page (HEEx escapes apostrophes and the like).
  defp html_text(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

  describe "sign in" do
    test "an unverified account is refused with the message and the resend form" do
      account = unverified()
      {view, html} = login(account.email)

      assert html =~ "This email address is not verified yet."
      assert html =~ html_text(LoginLive.not_verified_message())
      assert has_element?(view, "#resend-verification-form")
      # The form is filled with the address that was typed.
      assert has_element?(view, ~s(#resend-verification-form input[value="#{account.email}"]))
      refute_redirected(view)
    end

    test "an unverified account with a wrong password gets the usual refusal" do
      account = unverified()
      {view, html} = login(account.email, "not-the-password")
      assert html =~ "Invalid email or password."
      refute html =~ "not verified yet"
      refute has_element?(view, "#resend-verification-form")
    end

    test "a verified account signs in, with the token in a POST, never in a URL" do
      account = verified()
      {view, html} = login(account.email)
      refute_redirected(view)
      refute html =~ "/auth/callback?"
      assert has_element?(view, "#login-callback[phx-trigger-action]")

      conn = follow_trigger_action(form(view, "#login-callback"), build_conn())
      assert redirected_to(conn) == ~p"/dashboard"
      assert get_session(conn, :current_account_id) == account.id
    end

    test "an address typed with capital letters still signs in" do
      # Production report: "Schryan78@gmail.com" was bounced back to the sign-in page, because the
      # old callback compared the typed address with the stored lower-case one.
      account = verified()
      typed = String.upcase(String.first(account.email)) <> String.slice(account.email, 1..-1//1)
      {view, _html} = login(typed)
      assert has_element?(view, "#login-callback[phx-trigger-action]")

      conn = follow_trigger_action(form(view, "#login-callback"), build_conn())
      assert redirected_to(conn) == ~p"/dashboard"
      assert get_session(conn, :current_account_id) == account.id
    end

    test "a verified account with 2FA still goes to the code page" do
      account = verified()
      {:ok, _} = TwoFactor.enable(account, Totp.new_secret(), [])
      {view, _html} = login(account.email)
      {path, _flash} = assert_redirect(view)
      assert path =~ "/auth/totp-verify?"
    end

    test "the account can sign in once the email is verified" do
      account = unverified()
      {:ok, _} = Accounts.verify_email(account)
      {view, _html} = login(account.email)
      assert has_element?(view, "#login-callback[phx-trigger-action]")

      conn = follow_trigger_action(form(view, "#login-callback"), build_conn())
      assert redirected_to(conn) == ~p"/dashboard"
      assert get_session(conn, :current_account_id) == account.id
    end
  end

  describe "send the verification email again" do
    test "sends a new verification email to an unverified account" do
      account = unverified()
      {view, _html} = login(account.email)

      html = resend(view, account.email)
      assert html =~ html_text(LoginLive.resend_sent_message())

      assert [mail] = wait_for_mail(account.email)
      [_, token] = Regex.run(~r{/verify/([A-Za-z0-9_.-]+)}, mail.text_body)

      # The new link verifies the account, which can then sign in.
      conn = get(build_conn(), "/verify/#{token}")
      assert redirected_to(conn) == ~p"/login"
      assert Accounts.email_verified?(Accounts.get_by_email(account.email))
    end

    test "answers the same for an unknown address and a verified account, and sends nothing" do
      {:ok, view, _html} = live(build_conn(), ~p"/login")
      render_click(view, "show_resend", %{})

      unknown = email("nobody")
      verified = verified()
      pending = unverified()

      replies =
        for address <- [unknown, verified.email, pending.email] do
          html = resend(view, address)
          view |> element("#resend-notice") |> render() |> then(&{&1, html})
        end

      [{notice, _} | _] = replies
      assert notice =~ html_text(LoginLive.resend_sent_message())
      assert Enum.all?(replies, fn {n, _} -> n == notice end)

      assert [_] = wait_for_mail(pending.email)
      Process.sleep(100)
      assert mails_to(unknown) == []
      assert mails_to(verified.email) == []
    end

    test "is reachable from the sign-in page without a failed sign-in" do
      {:ok, view, html} = live(build_conn(), ~p"/login")
      assert html =~ "New accounts must verify their email address before signing in."
      refute has_element?(view, "#resend-verification-form")
      render_click(view, "show_resend", %{})
      assert has_element?(view, "#resend-verification-form")
    end

    test "is rate limited per address, the same way for a registered and an unknown address" do
      account = unverified()
      unknown = email("nobody")
      {:ok, view, _html} = live(build_conn(), ~p"/login")
      render_click(view, "show_resend", %{})

      for address <- [account.email, unknown] do
        for _ <- 1..3,
            do: assert(resend(view, address) =~ html_text(LoginLive.resend_sent_message()))

        html = resend(view, address)
        assert html =~ html_text(LoginLive.resend_limited_message())
        refute has_element?(view, "#resend-notice")
      end

      # Three mails at most for the account, none for the unknown address.
      Process.sleep(200)
      assert length(mails_to(account.email)) == 3
      assert mails_to(unknown) == []
    end
  end

  describe "texts" do
    test "the sign-up page and its success message say the email must be verified before signing in" do
      # The registration limit is per client address, which is the same for every test request.
      Hammer.delete_buckets("registration:unknown")

      {:ok, view, html} = live(build_conn(), ~p"/register")
      assert html =~ "Click the link in it to verify"
      assert html =~ "before you sign in"

      address = email("signup")

      render_submit(view, "register", %{
        "registration" => %{
          "email" => address,
          "password" => @password,
          "password_confirmation" => @password,
          "terms_accepted" => "true"
        }
      })

      {"/login", flash} = assert_redirect(view)

      assert flash["info"] ==
               "Account created. We sent a message to your email address. " <>
                 "Click the link in it to verify your address, then sign in."

      refute Accounts.email_verified?(Accounts.get_by_email(address))
    end
  end
end
