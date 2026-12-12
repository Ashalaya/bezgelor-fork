defmodule BezgelorDb.PasswordResetTest do
  @moduledoc """
  `BezgelorDb.Accounts.reset_password/2`, the database half of the website's password reset:
  a new SRP6 salt and verifier, once per set of old credentials, for an account that could sign
  in, ending its web sessions, login values and trusted addresses and leaving 2-Step
  Verification as it was.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorCrypto.{Password, Totp}
  alias BezgelorDb.{Accounts, Repo, TwoFactor}
  alias BezgelorDb.Schema.Account

  @old "oldpassword1"
  @new "newpassword2"

  defp email(prefix \\ "reset"), do: "#{prefix}#{System.unique_integer([:positive])}@test.local"

  defp account do
    {:ok, account} = Accounts.create_account(email(), @old)
    Repo.get!(Account, account.id)
  end

  defp reload(account), do: Repo.get!(Account, account.id)

  defp signs_in?(account, password),
    do: Password.verify_password(account.email, password, account.salt, account.verifier)

  test "the new password verifies and the old one does not" do
    account = account()
    assert {:ok, _} = Accounts.reset_password(account, @new)
    after_reset = reload(account)
    assert signs_in?(after_reset, @new)
    refute signs_in?(after_reset, @old)
    assert after_reset.web_sessions_revoked_at
  end

  test "an account struct read before the password changed cannot reset it again" do
    before = account()
    {:ok, _} = Accounts.update_password(before, "changedelsewhere")

    assert {:error, :stale} = Accounts.reset_password(before, @new)
    assert signs_in?(reload(before), "changedelsewhere")
  end

  test "two resets from the same starting point: only the first wins" do
    account = account()
    assert {:ok, _} = Accounts.reset_password(account, @new)
    assert {:error, :stale} = Accounts.reset_password(account, "thirdpassword")
    assert signs_in?(reload(account), @new)
  end

  test "game login values and trusted addresses are dropped; 2-Step Verification stays" do
    account = account()
    secret = Totp.new_secret()
    {:ok, account} = TwoFactor.enable(account, secret, ["hash"])
    {:ok, account} = Accounts.update_game_token(account, "AABB")
    {:ok, _} = Accounts.issue_session_key(account)
    {:ok, _} = TwoFactor.trust_ip(account.id, "203.0.113.9")
    before = reload(account)

    assert {:ok, _} = Accounts.reset_password(before, @new)

    after_reset = reload(account)
    assert after_reset.game_token == nil
    assert after_reset.game_token_issued_at == nil
    assert after_reset.session_key == nil
    assert after_reset.session_key_created_at == nil
    assert TwoFactor.list_trusted_ips(account.id) == []
    assert after_reset.totp_enabled_at == before.totp_enabled_at
    assert after_reset.totp_secret_encrypted == before.totp_secret_encrypted
    assert after_reset.backup_codes_hashed == before.backup_codes_hashed
  end

  test "an account that could not sign in is not reset" do
    {:ok, unverified} = Accounts.register_account(email("unverified"), @old)

    assert {:error, {:ineligible, :email_not_verified}} =
             Accounts.reset_password(unverified, @new)

    banned = account()
    {:ok, _} = Accounts.create_suspension(banned, "test", nil)
    assert {:error, {:ineligible, :account_banned}} = Accounts.reset_password(banned, @new)

    suspended = account()
    {:ok, _} = Accounts.create_suspension(suspended, "test", 3)
    assert {:error, {:ineligible, :account_suspended}} = Accounts.reset_password(suspended, @new)

    closed = account()
    {:ok, _} = Accounts.soft_delete_account(closed)
    # The struct is the one from before the closure: the state is read again.
    assert {:error, {:ineligible, :account_closed}} = Accounts.reset_password(closed, @new)

    for a <- [unverified, banned, suspended, closed], do: assert(signs_in?(reload(a), @old))
    refute Accounts.email_verified?(reload(unverified))
  end

  test "the length limits are those of every other password" do
    account = account()
    assert {:error, %Ecto.Changeset{}} = Accounts.reset_password(account, "short")

    assert {:error, %Ecto.Changeset{}} =
             Accounts.reset_password(account, String.duplicate("a", 17))

    assert signs_in?(reload(account), @old)
  end

  # As the website left accounts before the change of address remade the verifier: a new
  # address with the verifier of the old one, which no password matches.
  test "a reset repairs an account whose verifier was made from an earlier address" do
    account = account()
    new_address = email("moved")
    {:ok, broken} = account |> Ecto.Changeset.change(email: new_address) |> Repo.update()
    refute signs_in?(broken, @old)

    assert {:ok, _} = Accounts.reset_password(broken, @new)
    after_reset = reload(account)
    assert after_reset.email == new_address
    assert signs_in?(after_reset, @new)
  end

  test "it announces the reset" do
    account = account()
    id = account.id
    test = self()

    :telemetry.attach(
      "password-reset-test",
      [:bezgelor, :account, :password_reset],
      fn _, _, meta, _ -> send(test, {:reset, meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach("password-reset-test") end)

    {:ok, _} = Accounts.reset_password(account, @new)
    assert_receive {:reset, %{account_id: ^id}}
  end

  describe "change_email/3" do
    test "the same password verifies for the new address, in lower case" do
      account = account()
      new_address = email("Moved")

      assert {:ok, changed} = Accounts.change_email(account, String.upcase(new_address), @old)
      assert changed.email == String.downcase(new_address)
      assert signs_in?(reload(account), @old)
      assert reload(account).web_sessions_revoked_at
    end

    test "a wrong password, a stale account or a taken address changes nothing" do
      account = account()
      taken = account().email

      assert {:error, :wrong_password} = Accounts.change_email(account, email("n"), "notit12345")
      assert {:error, %Ecto.Changeset{}} = Accounts.change_email(account, taken, @old)
      assert {:error, %Ecto.Changeset{}} = Accounts.change_email(account, "not an address", @old)
      assert reload(account).email == account.email

      {:ok, _} = Accounts.update_password(account, @new)
      assert {:error, :stale} = Accounts.change_email(account, email("n"), @old)
      assert reload(account).email == account.email
    end

    test "a password from before the length limits is kept as it is" do
      long = String.duplicate("x", 20)
      {:ok, account} = Accounts.create_account(email(), long)

      assert {:ok, _} = Accounts.change_email(account, email("n"), long)
      assert signs_in?(reload(account), long)
    end
  end
end
