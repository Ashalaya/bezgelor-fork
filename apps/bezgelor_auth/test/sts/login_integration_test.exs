defmodule BezgelorAuth.Sts.LoginIntegrationTest do
  @moduledoc """
  STS login over TCP with a real SRP6 exchange and RC4, as the WildStar
  client does it: without and with 2-Step Verification (issue #21).
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorAuth.Test.StsClient
  alias BezgelorCrypto.Totp
  alias BezgelorDb.{Accounts, Repo, TwoFactor}
  alias BezgelorDb.Schema.Account

  @password "hunter22"
  @empty "<Request></Request>\n"

  setup do
    {ref, port} = StsClient.start_listener()
    on_exit(fn -> :ranch.stop_listener(ref) end)

    email = "sts#{System.unique_integer([:positive])}@test.local"
    {:ok, account} = Accounts.create_account(email, @password)
    %{port: port, email: email, account: account}
  end

  defp enable_2fa(account) do
    secret = Totp.new_secret()
    {codes, hashes} = Totp.generate_backup_codes()
    {:ok, _} = TwoFactor.enable(account, secret, hashes)
    {secret, codes}
  end

  defp now, do: System.os_time(:second)

  defp game_token(account), do: Repo.get!(Account, account.id).game_token

  # Password accepted, first LoginFinish sent: returns {client, status, body}.
  defp login_to_finish(port, email, finish_body \\ @empty) do
    c = StsClient.connect(port)
    {c, 200, _} = StsClient.srp_login(c, email, @password)
    StsClient.request(c, "/Auth/LoginFinish", finish_body)
  end

  defp verify(c, code),
    do: StsClient.request(c, "/Auth/VerifySecondaryAuth", "<Request><AuthType>5</AuthType><Value>#{code}</Value></Request>")

  describe "without 2FA" do
    test "login, finish and game token", %{port: port, email: email, account: account} do
      {c, 200, finish} = login_to_finish(port, email)
      assert finish =~ "<AccessMask>1</AccessMask>"
      refute finish =~ "<AuthType>"
      {c, 200, token} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
      assert Regex.run(~r/<Token>([0-9a-f-]{36})<\/Token>/, token)
      assert game_token(account)
      StsClient.close(c)
    end

    # vm1 2026-11-01: a second login on a connection that already completed one.
    test "a second login on an authenticated connection completes", %{port: port, email: email} do
      {c, 200, _} = login_to_finish(port, email)
      {c, 200, _} = StsClient.request(c, "/Sts/Ping", "<Ping/>")
      {c, 200, _} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
      {c, 200, _} = StsClient.srp_login(c, email, @password)
      {c, 200, finish} = StsClient.request(c, "/Auth/LoginFinish", @empty)
      assert finish =~ "<AccessMask>1</AccessMask>"
      {_c, 200, token} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
      assert token =~ "<Token>"
    end

    test "a wrong password is refused with 3002", %{port: port, email: email} do
      c = StsClient.connect(port)
      {_c, 401, body} = StsClient.srp_login(c, email, "wrong")
      assert body =~ ~s(code="3002")
    end

    # bez-k91: an unknown email is refused with the 3002 code too (the client
    # shows "Invalid account name or password"); 400 carries no code and the
    # client shows "Unhandled NC Platform Error 15". The refusal comes at KeyData,
    # as for a wrong password, so LoginStart does not tell which emails have
    # accounts (BezgelorAuth.Sts.UnknownEmailTest).
    test "an unknown email is refused with 3002, not an unhandled error", %{port: port} do
      c = StsClient.connect(port)
      {_c, 401, body} = StsClient.srp_login(c, "nobody@nowhere.test", @password)
      assert body =~ ~s(code="3002")
    end

    test "LoginFinish without the password proof gets no game token", %{port: port, email: email, account: account} do
      c = StsClient.connect(port)
      {c, 200, _} = StsClient.request(c, "/Auth/LoginStart", "<Request>\n<LoginName>#{email}</LoginName>\n</Request>\n")
      {c, 401, _} = StsClient.request(c, "/Auth/LoginFinish", @empty)
      {_c, 401, _} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
      assert game_token(account) == nil
    end
  end

  # A new account (website sign-up) cannot log in until its email is verified. LoginStart does
  # not tell: it answers as for any account, and only a correct password proof is refused, with
  # STS error 3320 (the client's text 758613, "The email address associated with this NCSOFT
  # account has not yet been verified..."). A wrong password gets the 3002 reply of any wrong
  # password, so the refusal tells nothing to someone who does not know the password. No session
  # key and no game token.
  describe "email verification" do
    defp unverified_account do
      email = "unverified#{System.unique_integer([:positive])}@test.local"
      {:ok, account} = Accounts.register_account(email, @password)
      refute Accounts.email_verified?(account)
      {email, account}
    end

    defp login_start(c, email),
      do: StsClient.request(c, "/Auth/LoginStart", "<Request>\n<LoginName>#{email}</LoginName>\n</Request>\n")

    test "an unverified account's LoginStart is answered as any account's", %{port: port} do
      {email, _account} = unverified_account()
      c = StsClient.connect(port)
      assert {_c, 200, _salt, _b} = StsClient.login_start(c, email)
    end

    test "the right password is refused with 3320 and gets no game token", %{port: port} do
      {email, account} = unverified_account()
      c = StsClient.connect(port)
      {c, 403, body} = StsClient.srp_login(c, email, @password)
      assert body =~ ~s(code="3320")
      refute body =~ "<KeyData>"

      # No session key was made: no finish, no token.
      {c, 401, _} = StsClient.request(c, "/Auth/LoginFinish", @empty)
      {_c, 401, _} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
      assert game_token(account) == nil
    end

    test "a wrong password is refused with 3002, as for any account", %{port: port} do
      {email, _account} = unverified_account()
      c = StsClient.connect(port)
      {_c, 401, body} = StsClient.srp_login(c, email, "wrong")
      assert body =~ ~s(code="3002")
      refute body =~ "3320"
    end

    test "a verified account logs in; the same account logs in once its email is verified", %{port: port, email: email} do
      # create_account (tests, bots, administration) makes verified accounts.
      assert Accounts.email_verified?(Accounts.get_by_email(email))
      {c, 200, _} = login_to_finish(port, email)
      {_c, 200, token} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
      assert token =~ "<Token>"

      {new_email, account} = unverified_account()
      {:ok, _} = Accounts.verify_email(account)
      {c, 200, finish} = login_to_finish(port, new_email)
      assert finish =~ "<AccessMask>1</AccessMask>"
      {_c, 200, token} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
      assert token =~ "<Token>"
      assert game_token(account)
    end

    test "a banned unverified account is refused as banned (3023 at LoginFinish), not as unverified", %{port: port} do
      {email, _account} = unverified_account()
      {:ok, _} = Accounts.create_suspension(Accounts.get_by_email(email), "test", nil)
      c = StsClient.connect(port)
      {c, 200, _} = StsClient.srp_login(c, email, @password)
      {_c, 403, body} = StsClient.request(c, "/Auth/LoginFinish", @empty)
      assert body =~ ~s(code="3023")
    end
  end

  # A banned, suspended or closed account is answered at LoginStart as any account is, so the
  # login does not tell which emails have such an account; only the right password is refused,
  # and a wrong one gets the usual 3002 reply. A closed account gets 3002 ("Invalid account name or
  # password") at KeyData. A banned or suspended one passes KeyData and gets 3023 at LoginFinish
  # (the client's text 588395, "This account is currently suspended...") before any code is asked.
  defp put_in_state(:banned, account), do: Accounts.create_suspension(account, "test", nil)
  defp put_in_state(:suspended, account), do: Accounts.create_suspension(account, "test", 7)
  defp put_in_state(:closed, account), do: Accounts.soft_delete_account(account)

  for kind <- [:banned, :suspended, :closed] do
    describe "#{kind} account" do
      setup %{account: account} do
        {:ok, _} = put_in_state(unquote(kind), account)
        :ok
      end

      test "LoginStart is answered as any account's", %{port: port, email: email} do
        c = StsClient.connect(port)
        assert {_c, 200, _salt, _b} = StsClient.login_start(c, email)
      end

      if unquote(kind) == :closed do
        test "the right password is refused with 3002 and gets no game token", %{
          port: port,
          email: email,
          account: account
        } do
          c = StsClient.connect(port)
          {c, 403, body} = StsClient.srp_login(c, email, @password)
          assert body =~ ~s(code="3002")
          refute body =~ "<KeyData>"

          {c, 401, _} = StsClient.request(c, "/Auth/LoginFinish", @empty)
          {_c, 401, _} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
          assert game_token(account) == nil
        end
      else
        test "the right password passes KeyData and is refused with 3023 at LoginFinish", %{
          port: port,
          email: email,
          account: account
        } do
          c = StsClient.connect(port)
          {c, 200, _} = StsClient.srp_login(c, email, @password)
          {c, 403, body} = StsClient.request(c, "/Auth/LoginFinish", @empty)
          assert body =~ ~s(code="3023")
          refute body =~ "<AccessMask>"
          refute body =~ "<AuthType>"

          # No game token, now or on a retry of LoginFinish.
          {c, 401, _} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
          {c, 403, again} = StsClient.request(c, "/Auth/LoginFinish", @empty)
          assert again =~ ~s(code="3023")
          {_c, 401, _} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
          assert game_token(account) == nil
        end

        test "the refusal comes before the 2FA code is asked", %{port: port, email: email, account: account} do
          enable_2fa(account)
          c = StsClient.connect(port)
          {c, 200, _} = StsClient.srp_login(c, email, @password)
          {_c, 403, body} = StsClient.request(c, "/Auth/LoginFinish", @empty)
          assert body =~ ~s(code="3023")
          refute body =~ "<AuthType>"
        end

        test "an account banned after its password proof is still refused at LoginFinish", %{
          port: port,
          email: email,
          account: account
        } do
          # The setup put the account in this state; lift it, prove the password, then restore it.
          for s <- Repo.preload(account, :suspensions).suspensions, do: Repo.delete!(s)
          c = StsClient.connect(port)
          {c, 200, _} = StsClient.srp_login(c, email, @password)
          {:ok, _} = put_in_state(unquote(kind), Accounts.get_by_id(account.id))
          {c, 403, body} = StsClient.request(c, "/Auth/LoginFinish", @empty)
          assert body =~ ~s(code="3023")
          {_c, 401, _} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
          assert game_token(account) == nil
        end
      end

      test "a wrong password is refused with 3002 as for any account", %{port: port, email: email} do
        c = StsClient.connect(port)
        {_c, 401, body} = StsClient.srp_login(c, email, "wrong")
        assert body =~ ~s(code="3002")
      end
    end
  end

  test "a suspension that has run out no longer refuses the login", %{port: port, email: email, account: account} do
    {:ok, suspension} = Accounts.create_suspension(account, "test", 1)
    past = DateTime.add(DateTime.utc_now(), -3600, :second) |> DateTime.truncate(:second)
    suspension |> Ecto.Changeset.change(%{end_time: past}) |> Repo.update!()
    {c, 200, finish} = login_to_finish(port, email)
    assert finish =~ "<AccessMask>1</AccessMask>"
    {_c, 200, token} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
    assert token =~ "<Token>"
  end

  describe "with 2FA" do
    test "keypad, code, second LoginFinish, game token", %{port: port, email: email, account: account} do
      {secret, _} = enable_2fa(account)
      {c, 200, finish} = login_to_finish(port, email)
      assert finish =~ "<AuthType>5</AuthType>"

      # No token while the code is pending
      {c, 401, _} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
      assert game_token(account) == nil

      {c, 200, _} = verify(c, Totp.code(secret, now()))
      {c, 200, finish2} = StsClient.request(c, "/Auth/LoginFinish", "<Request/>")
      refute finish2 =~ "<AuthType>"
      assert finish2 =~ "<AccessMask>1</AccessMask>"
      {_c, 200, token} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
      assert token =~ "<Token>"
      assert game_token(account)
      # Not remembered unless asked
      assert TwoFactor.list_trusted_ips(account.id) == []
    end

    test "a wrong code is refused with 3002 and gives no token", %{port: port, email: email, account: account} do
      enable_2fa(account)
      {c, 200, _} = login_to_finish(port, email)
      {c, 401, body} = verify(c, "000000")
      assert body =~ ~s(code="3002")
      # The keypad is gone: a retry on this connection, or LoginFinish, gets nowhere
      {c, 400, _} = verify(c, "000000")
      {c, 200, again} = StsClient.request(c, "/Auth/LoginFinish", @empty)
      assert again =~ "<AuthType>5</AuthType>"
      {_c, 401, _} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
      assert game_token(account) == nil
    end

    test "a used code can't be replayed on another connection", %{port: port, email: email, account: account} do
      {secret, _} = enable_2fa(account)
      code = Totp.code(secret, now())
      {c1, 200, _} = login_to_finish(port, email)
      {_c1, 200, _} = verify(c1, code)
      {c2, 200, _} = login_to_finish(port, email)
      {_c2, 401, _} = verify(c2, code)
    end

    test "backup codes don't work on the game keypad", %{port: port, email: email, account: account} do
      {_secret, [backup | _]} = enable_2fa(account)
      {c, 200, _} = login_to_finish(port, email)
      {_c, 401, _} = verify(c, backup)
      assert TwoFactor.remaining_backup_codes(Repo.get!(Account, account.id)) == Totp.backup_code_count()
    end

    test "Remember IP: the next login skips the keypad", %{port: port, email: email, account: account} do
      {secret, _} = enable_2fa(account)
      {c, 200, _} = login_to_finish(port, email)
      {c, 200, _} = verify(c, Totp.code(secret, now()))
      {_c, 200, _} = StsClient.request(c, "/Auth/LoginFinish", "<Request><RegisterVerifiedIp>1</RegisterVerifiedIp></Request>")
      assert [%{ip: "127.0.0.1"}] = TwoFactor.list_trusted_ips(account.id)

      {c, 200, finish} = login_to_finish(port, email)
      refute finish =~ "<AuthType>"
      {c, 200, _} = StsClient.request(c, "/Auth/RequestGameToken", @empty)

      # Character select lists it and can forget it
      {c, 200, page} = StsClient.request(c, "/Auth/PageVerifiedIps", "<Request><PageIndex>1</PageIndex><PageSize>10</PageSize><UserId>X</UserId></Request>")
      assert page =~ "<TotalCount>1</TotalCount>"
      assert page =~ "<NetAddress>127.0.0.1</NetAddress>"
      assert page =~ "<Registered>"

      {c, 200, _} =
        StsClient.request(c, "/Auth/UnregisterVerifiedIp", "<Request><NetAddresses><NetAddress>127.0.0.1</NetAddress></NetAddresses><UserId>X</UserId></Request>")

      {_c, 200, page} = StsClient.request(c, "/Auth/PageVerifiedIps", "<Request></Request>")
      assert page =~ "<TotalCount>0</TotalCount>"
      assert TwoFactor.list_trusted_ips(account.id) == []
    end

    test "a trusted IP from before 2FA was reset doesn't outlive the reset", %{port: port, email: email, account: account} do
      enable_2fa(account)
      {:ok, _} = TwoFactor.trust_ip(account.id, "127.0.0.1")
      {:ok, _} = TwoFactor.admin_reset(Repo.get!(Account, account.id))
      enable_2fa(Repo.get!(Account, account.id))
      {_c, 200, finish} = login_to_finish(port, email)
      assert finish =~ "<AuthType>5</AuthType>"
    end

    test "five wrong codes lock it: LoginFinish is then refused with 3023", %{port: port, email: email, account: account} do
      {secret, _} = enable_2fa(account)

      for _ <- 1..TwoFactor.max_failures() do
        {c, 200, _} = login_to_finish(port, email)
        {_c, 401, _} = verify(c, "000000")
      end

      {c, 403, body} = login_to_finish(port, email)
      assert body =~ ~s(code="3023")
      {_c, 401, _} = StsClient.request(c, "/Auth/RequestGameToken", @empty)
      assert game_token(account) == nil

      # The portal refuses too while locked (one shared limit)
      assert {:error, :locked} = TwoFactor.verify(Repo.get!(Account, account.id), Totp.code(secret, now()))
    end

    test "trusted-IP list needs an authenticated session", %{port: port, email: email, account: account} do
      enable_2fa(account)
      {c, 200, _} = login_to_finish(port, email)
      {_c, 401, _} = StsClient.request(c, "/Auth/PageVerifiedIps", "<Request></Request>")
    end
  end
end
