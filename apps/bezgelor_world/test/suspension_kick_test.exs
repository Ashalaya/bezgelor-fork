defmodule BezgelorWorld.SuspensionKickTest do
  @moduledoc """
  A ban disconnects the player (bez-7yg8). The kick sits in
  `BezgelorDb.Accounts.create_suspension/3`, the one place a suspension is created,
  so these tests create suspensions through it and watch the player's connection
  (the test process stands in for it) for the disconnect.
  """
  use BezgelorDb.DataCase

  @moduletag :no_client_data
  @moduletag :database

  alias BezgelorDb.{Accounts, ChatModeration}
  alias BezgelorWorld.WorldManager

  setup do
    {account, character} = account_with_character()
    {:ok, account: account, character: character}
  end

  defp online(account, character) do
    :ok = WorldManager.register_session(account.id, character.id, character.name, self())
    on_exit(fn -> WorldManager.unregister_session(account.id) end)
  end

  test "banning an online account disconnects it", %{account: account, character: character} do
    online(account, character)

    {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)

    assert_receive {:disconnect, "Your account has been banned"}
  end

  test "a timed suspension disconnects it too", %{account: account, character: character} do
    online(account, character)

    {:ok, _} = Accounts.create_suspension(account, "Spam", 3)

    assert_receive {:disconnect, "Your account has been suspended"}
  end

  test "banning an account that is not online does nothing", %{account: account} do
    {:ok, suspension} = Accounts.create_suspension(account, "Cheating", nil)

    assert suspension.id
    refute_receive {:disconnect, _}
  end

  test "banning one account leaves another online account connected", %{account: account, character: character} do
    online(account, character)
    {other, _} = account_with_character()

    {:ok, _} = Accounts.create_suspension(other, "Cheating", nil)

    refute_receive {:disconnect, _}
  end

  test "a failed suspension kicks nobody", %{account: account, character: character} do
    online(account, character)

    assert {:error, _} = Accounts.create_suspension(%{account | id: -1}, "Cheating", nil)

    refute_receive {:disconnect, _}
  end

  test "closing an online account disconnects it", %{account: account, character: character} do
    online(account, character)

    {:ok, _} = Accounts.soft_delete_account(account)

    assert_receive {:disconnect, "Your account has been closed"}
  end

  test "resetting the password of an online account disconnects it", %{account: account, character: character} do
    online(account, character)

    {:ok, _} = Accounts.reset_password(Accounts.get_by_id(account.id), "newpassword2")

    assert_receive {:disconnect, "Your password has been reset"}
  end

  test "changing the address of an online account disconnects it", %{account: account, character: character} do
    online(account, character)
    {:ok, account} = Accounts.update_password(Accounts.get_by_id(account.id), "knownpassword")
    {:ok, account} = Accounts.verify_email(account)

    {:ok, _} = Accounts.change_email(account, "moved#{account.id}@example.invalid", "knownpassword")

    assert_receive {:disconnect, "Your email address has been changed"}
  end

  test "changing the password on the website disconnects it", %{account: account, character: character} do
    online(account, character)

    {:ok, _} = Accounts.update_password(Accounts.get_by_id(account.id), "changedpassword")

    assert_receive {:disconnect, "Your password has been changed"}
  end

  test "an administrator's kick ends the account's game login values", %{account: account, character: character} do
    online(account, character)
    {:ok, account} = Accounts.update_session_key(account, Accounts.encode_session_key(:crypto.strong_rand_bytes(16)))
    {:ok, _} = Accounts.update_game_token(account, "TOKEN#{account.id}")

    :ok = BezgelorWorld.Portal.kick_player(account.id, "Kicked by administrator")

    assert_receive {:disconnect, "Kicked by administrator"}
    assert %{session_key: nil, game_token: nil} = Accounts.get_by_id(account.id)
  end

  test "a mute does not kick", %{account: account, character: character} do
    online(account, character)

    {:ok, _} =
      ChatModeration.mute(%{character_id: character.id, account_id: account.id, reason: "Spam", minutes: 10})

    refute_receive {:disconnect, _}
  end
end
