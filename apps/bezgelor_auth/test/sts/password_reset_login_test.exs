defmodule BezgelorAuth.Sts.PasswordResetLoginTest do
  @moduledoc """
  A password set by the website's reset works in the game: the STS server's own SRP6 exchange,
  over TCP and as the client does it, accepts the new password and refuses the old one, and
  2-Step Verification is asked for as before, also from an address trusted before the reset.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorAuth.Test.StsClient
  alias BezgelorCrypto.Totp
  alias BezgelorDb.{Accounts, TwoFactor}

  @old "oldpassword1"
  @new "newpassword2"
  @empty "<Request></Request>\n"

  setup do
    {ref, port} = StsClient.start_listener()
    on_exit(fn -> :ranch.stop_listener(ref) end)

    # Typed with capitals at sign-up; the account stores it in lower case.
    typed = "Reset.Player#{System.unique_integer([:positive])}@Test.Local"
    {:ok, account} = Accounts.register_account(typed, @old)
    {:ok, account} = Accounts.verify_email(account)
    %{port: port, email: String.downcase(typed), account: account}
  end

  test "the new password logs in to the game and the old one does not", %{
    port: port,
    email: email,
    account: account
  } do
    {:ok, _} = Accounts.reset_password(account, @new)

    c = StsClient.connect(port)
    {c, 200, _} = StsClient.srp_login(c, email, @new)
    {c, 200, finish} = StsClient.request(c, "/Auth/LoginFinish", @empty)
    assert finish =~ "<AccessMask>1</AccessMask>"
    {_c, 200, token} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
    assert token =~ "<Token>"

    c = StsClient.connect(port)
    {_c, 401, body} = StsClient.srp_login(c, email, @old)
    assert body =~ ~s(code="3002")
  end

  test "2-Step Verification is still asked for, from a previously trusted address too", %{
    port: port,
    email: email,
    account: account
  } do
    {:ok, account} = TwoFactor.enable(account, Totp.new_secret(), [])
    {:ok, _} = TwoFactor.trust_ip(account.id, "127.0.0.1")
    {:ok, _} = Accounts.reset_password(account, @new)

    c = StsClient.connect(port)
    {c, 200, _} = StsClient.srp_login(c, email, @new)
    {c, 200, finish} = StsClient.request(c, "/Auth/LoginFinish", @empty)
    assert finish =~ "<AuthType>5</AuthType>"
    {_c, 401, _} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
  end

  test "a game login made before the reset gets no new game token", %{
    port: port,
    email: email,
    account: account
  } do
    c = StsClient.connect(port)
    {c, 200, _} = StsClient.srp_login(c, email, @old)
    {c, 200, _} = StsClient.request(c, "/Auth/LoginFinish", @empty)

    {:ok, _} = Accounts.reset_password(account, @new)

    {_c, 401, _} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
    assert Accounts.get_by_id(account.id).game_token == nil
  end

  test "after a change of address the same password logs in to the game", %{
    port: port,
    email: email,
    account: account
  } do
    new_address = "moved" <> email
    {:ok, _} = Accounts.change_email(account, new_address, @old)

    c = StsClient.connect(port)
    {c, 200, _} = StsClient.srp_login(c, new_address, @old)
    {c, 200, finish} = StsClient.request(c, "/Auth/LoginFinish", @empty)
    assert finish =~ "<AccessMask>1</AccessMask>"
    {_c, 200, token} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
    assert token =~ "<Token>"
  end
end
