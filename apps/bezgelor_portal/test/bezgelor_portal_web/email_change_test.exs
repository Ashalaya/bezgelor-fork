defmodule BezgelorPortalWeb.EmailChangeTest do
  @moduledoc """
  Confirming a new email address. The SRP6 salt and verifier are made from the address and the
  password, and only they are stored, so the page behind the mailed link asks for the current
  password and remakes both for the new address. The same password then signs in, on the website
  and in the game. Opening the link changes nothing.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import ExUnit.CaptureLog

  alias BezgelorDb.{Accounts, Repo, TwoFactor}
  alias BezgelorDb.Schema.Account
  alias BezgelorPortal.{Auth, Notifier}
  alias Swoosh.Adapters.Local.Storage.Memory, as: Mailbox

  @password "samepassword1"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    Mailbox.delete_all()
    :ok
  end

  defp email(prefix), do: "#{prefix}#{System.unique_integer([:positive])}@example.invalid"

  defp account do
    {:ok, account} = Accounts.create_account(email("old"), @password)
    reload(account)
  end

  defp reload(account), do: Repo.get!(Account, account.id)

  defp visitor do
    n = System.unique_integer([:positive])
    ip = "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"
    put_req_header(build_conn(), "x-forwarded-for", ip)
  end

  # The path of the link mailed to the new address.
  defp link_for(account, new_address) do
    {:ok, _} = Notifier.deliver_email_change_verification(reload(account), new_address)
    mail = Enum.find(Mailbox.all(), &(&1.to == [{"", new_address}]))
    [path] = Regex.run(~r{/verify-email-change/[A-Za-z0-9_.\-]+}, mail.text_body)
    Mailbox.delete_all()
    path
  end

  defp confirm(path, password \\ @password, conn \\ nil),
    do: post(conn || visitor(), path, %{"confirm" => %{"password" => password}})

  defp assert_unchanged(account) do
    now = reload(account)
    assert {now.email, now.salt, now.verifier} == {account.email, account.salt, account.verifier}
  end

  defp assert_dead(conn) do
    html = html_response(conn, 200)
    assert html =~ "This link does not work"
    refute html =~ ~s(name="confirm[password]")
  end

  test "the same password signs in with the new address, and no longer with the old" do
    account = account()
    new_address = email("new")

    conn = confirm(link_for(account, new_address))
    assert redirected_to(conn) == "/login"
    assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "email address is changed"
    refute get_session(conn, :current_account_id)

    assert reload(account).email == new_address
    assert {:ok, signed_in} = Auth.authenticate(new_address, @password)
    assert signed_in.id == account.id
    assert {:error, :invalid_credentials} = Auth.authenticate(account.email, @password)
  end

  test "opening the link changes nothing and asks for the password" do
    account = account()
    new_address = email("new")
    path = link_for(account, new_address)

    for _ <- 1..2 do
      conn = get(visitor(), path)
      html = html_response(conn, 200)
      assert html =~ ~s(name="confirm[password]")
      assert html =~ ~s(name="_csrf_token")
      assert html =~ new_address
      assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    assert_unchanged(account)
  end

  test "a wrong or missing password changes nothing, and the link still works" do
    account = account()
    path = link_for(account, email("new"))

    assert html_response(confirm(path, "wrongpassword"), 200) =~ "not the current password"
    assert html_response(post(visitor(), path, %{}), 200) =~ "not the current password"
    assert html_response(post(visitor(), path, %{"confirm" => %{"password" => ["x"]}}), 200)
    assert_unchanged(account)

    assert redirected_to(confirm(path)) == "/login"
  end

  test "wrong passwords are limited per account, also from many client addresses" do
    account = account()
    path = link_for(account, email("new"))

    for _ <- 1..5, do: assert(html_response(confirm(path, "wrongpassword"), 200))

    assert html_response(confirm(path), 429) =~ "Too many"
    assert html_response(confirm(link_for(account, email("other"))), 429) =~ "Too many"
    assert_unchanged(account)
  end

  test "CSRF protected" do
    account = account()
    path = link_for(account, email("new"))

    assert_raise Plug.CSRFProtection.InvalidCSRFTokenError, fn ->
      confirm(path, @password, put_private(visitor(), :plug_skip_csrf_protection, false))
    end

    assert_unchanged(account)
  end

  test "the link works once, also after the address is changed back" do
    account = account()
    new_address = email("new")
    path = link_for(account, new_address)
    assert redirected_to(confirm(path)) == "/login"

    assert redirected_to(confirm(link_for(account, account.email))) == "/login"

    assert_dead(confirm(path))
    assert_dead(get(visitor(), path))
    assert reload(account).email == account.email
  end

  test "the link expires after a day, and forged or older-format codes are refused" do
    account = account()
    new_address = email("new")
    now = System.system_time(:second)
    old = Notifier.email_change_token(account, new_address, signed_at: now - 86_401)

    older_format =
      Phoenix.Token.sign(BezgelorPortalWeb.Endpoint, "email_change", {account.id, new_address})

    for token <- [old, older_format, "forged"] do
      assert_dead(get(visitor(), "/verify-email-change/#{token}"))
      assert_dead(confirm("/verify-email-change/#{token}"))
    end

    assert_unchanged(account)
  end

  test "a password change after the request ends the link" do
    account = account()
    path = link_for(account, email("new"))
    {:ok, changed} = Accounts.update_password(account, "anotherpass12")

    assert_dead(confirm(path, "anotherpass12"))
    assert reload(account).email == changed.email
  end

  test "a closed, banned or suspended account's address is not changed" do
    for block <- [
          &Accounts.create_suspension(&1, "test", nil),
          &Accounts.create_suspension(&1, "test", 3),
          &Accounts.soft_delete_account/1
        ] do
      account = account()
      path = link_for(account, email("new"))
      {:ok, _} = block.(account)
      assert_dead(confirm(path))
      assert reload(account).email == account.email
    end
  end

  test "an address taken meanwhile is not taken over, and only the right password learns it" do
    account = account()
    wanted = email("wanted")
    path = link_for(account, wanted)
    {:ok, _} = Accounts.create_account(wanted, "someoneelse12")

    refute html_response(confirm(path, "wrongpassword"), 200) =~ "already in use"
    assert html_response(confirm(path), 200) =~ "already in use"
    assert reload(account).email == account.email
  end

  test "sessions end as after a password reset; 2-Step Verification stays" do
    account = account()
    {:ok, account} = TwoFactor.enable(account, BezgelorCrypto.Totp.new_secret(), [])
    {:ok, _} = TwoFactor.trust_ip(account.id, "203.0.113.7")
    conn = post(build_conn(), "/auth/callback", %{"login_token" => Auth.login_token(account)})
    assert conn |> recycle() |> get("/dashboard") |> html_response(200)
    BezgelorPortalWeb.Endpoint.subscribe(get_session(conn, :live_socket_id))

    confirm(link_for(account, email("new")))

    assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
    assert conn |> recycle() |> get("/dashboard") |> redirected_to() == "/login"
    assert TwoFactor.enabled?(reload(account))
    assert TwoFactor.list_trusted_ips(account.id) == []
  end

  test "the password is not logged, and the change is" do
    account = account()
    path = link_for(account, email("new"))
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      capture_log(fn ->
        confirm(path, "wrongpassword")
        confirm(path)
      end)

    Logger.configure(level: level)

    assert log =~ "[EmailChange] address changed for account #{account.id}"
    refute log =~ @password
    refute log =~ "wrongpassword"
  end

  test "the mail and the settings page say the password will be asked for" do
    account = account()
    address = email("new")
    {:ok, _} = Notifier.deliver_email_change_verification(account, address)
    [mail] = Mailbox.all()
    assert mail.text_body =~ "current password"
    assert mail.html_body =~ "current password"
  end
end
