defmodule BezgelorDb.DiscordLinkTest do
  @moduledoc """
  Linking a Discord account to a game account (issue #2048): one Discord user per account and one
  account per Discord user, a cooldown before an account or a Discord user moves to a different
  partner after an unlink, audit rows for link and unlink, and the badge opt-out the community bot
  reads.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  import Ecto.Query

  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorDb.Schema.{Account, AdminAuditLog}

  @alice %{id: "112233445566778899", username: "alice_on_discord"}
  @bob %{id: "998877665544332211", username: "bob_on_discord"}

  defp reload(account), do: Repo.get!(Account, account.id)

  defp audit(account, action) do
    Repo.all(
      from(l in AdminAuditLog,
        where: l.target_type == "account" and l.target_id == ^account.id and l.action == ^action,
        order_by: [asc: l.id]
      )
    )
  end

  test "an account has no link and shows its badge by default" do
    account = create_account("discord")
    assert account.discord_id == nil
    assert reload(account).discord_badge_hidden == false
  end

  test "linking stores the numeric id, the name and the time, and writes an audit row" do
    account = create_account("discord")
    assert {:ok, linked} = Accounts.link_discord(account, @alice)

    linked = reload(linked)
    assert linked.discord_id == @alice.id
    assert linked.discord_username == @alice.username
    assert %DateTime{} = linked.discord_linked_at

    assert [row] = audit(account, "account.discord_link")
    assert row.admin_account_id == account.id
    assert row.details["discord_id"] == @alice.id
    assert row.details["discord_username"] == @alice.username

    assert Accounts.get_by_discord_id(@alice.id).id == account.id
  end

  test "an id that is not a Discord user id is refused" do
    account = create_account("discord")

    for bad <- ["", "abc", "12 34", "-1", String.duplicate("9", 21), nil] do
      assert {:error, :invalid_id} = Accounts.link_discord(account, %{id: bad, username: "x"})
    end

    assert reload(account).discord_id == nil
    assert audit(account, "account.discord_link") == []
  end

  test "a Discord user already linked to another account is refused" do
    first = create_account("discord")
    second = create_account("discord")
    assert {:ok, _} = Accounts.link_discord(first, @alice)

    assert {:error, :taken} = Accounts.link_discord(second, @alice)
    assert reload(second).discord_id == nil
    assert audit(second, "account.discord_link") == []
  end

  test "the database itself holds one account per Discord user" do
    first = create_account("discord")
    second = create_account("discord")
    assert {:ok, _} = Accounts.link_discord(first, @alice)

    assert_raise Postgrex.Error, ~r/accounts_discord_id_unique_index/, fn ->
      Repo.update_all(from(a in Account, where: a.id == ^second.id), set: [discord_id: @alice.id])
    end
  end

  test "an account linked to one Discord user must unlink before linking another" do
    account = create_account("discord")
    assert {:ok, account} = Accounts.link_discord(account, @alice)
    assert {:error, :already_linked} = Accounts.link_discord(account, @bob)
    assert reload(account).discord_id == @alice.id
  end

  test "linking the same Discord user again refreshes the name" do
    account = create_account("discord")
    assert {:ok, account} = Accounts.link_discord(account, @alice)
    assert {:ok, account} = Accounts.link_discord(account, %{@alice | username: "alice_renamed"})
    assert reload(account).discord_username == "alice_renamed"
  end

  test "unlinking clears the link and writes an audit row with the Discord id" do
    account = create_account("discord")
    assert {:ok, account} = Accounts.link_discord(account, @alice)
    assert {:ok, account} = Accounts.unlink_discord(account)

    account = reload(account)
    assert account.discord_id == nil
    assert account.discord_username == nil
    assert account.discord_linked_at == nil

    assert [row] = audit(account, "account.discord_unlink")
    assert row.details["discord_id"] == @alice.id

    assert {:error, :not_linked} = Accounts.unlink_discord(account)
  end

  test "a staff unlink is audited under the staff account and starts no cooldown" do
    first = create_account("discord")
    second = create_account("discord")
    staff = create_account("staff")
    assert {:ok, first} = Accounts.link_discord(first, @alice)
    assert {:ok, first} = Accounts.unlink_discord(first, by: staff)

    assert reload(first).discord_id == nil
    assert audit(first, "account.discord_unlink") == []
    assert [row] = audit(first, "user.discord_unlink")
    assert row.admin_account_id == staff.id
    assert row.details["discord_id"] == @alice.id
    assert row.details["discord_username"] == @alice.username

    # The new account takes the Discord user, and the old one may link another, at once
    assert {:ok, _} = Accounts.link_discord(second, @alice)
    assert {:ok, _} = Accounts.link_discord(first, @bob)
  end

  test "a staff unlink works on a closed account" do
    account = create_account("discord")
    assert {:ok, account} = Accounts.link_discord(account, @alice)
    assert {:ok, account} = Accounts.soft_delete_account(account)
    assert {:ok, _} = Accounts.unlink_discord(account, by: create_account("staff"))
    assert reload(account).discord_id == nil
  end

  describe "the cooldown after an unlink" do
    test "the account cannot link a different Discord user until it ends" do
      account = create_account("discord")
      now = DateTime.utc_now()
      assert {:ok, account} = Accounts.link_discord(account, @alice, now: now)
      assert {:ok, account} = Accounts.unlink_discord(account, now: now)

      cooldown = Accounts.discord_relink_cooldown_seconds()
      ends = DateTime.add(now, cooldown, :second)

      # The cooldown counts from the unlink's audit row, written within a moment of `now`
      assert {:error, {:cooldown, until}} =
               Accounts.link_discord(account, @bob,
                 now: DateTime.add(now, cooldown - 60, :second)
               )

      assert abs(DateTime.diff(until, ends, :second)) <= 2

      assert reload(account).discord_id == nil

      assert {:ok, _} =
               Accounts.link_discord(account, @bob, now: DateTime.add(now, cooldown + 1, :second))
    end

    test "the same Discord user can link back at once" do
      account = create_account("discord")
      assert {:ok, account} = Accounts.link_discord(account, @alice)
      assert {:ok, account} = Accounts.unlink_discord(account)
      assert {:ok, account} = Accounts.link_discord(account, @alice)
      assert reload(account).discord_id == @alice.id
    end

    test "the Discord user cannot move to another account until it ends" do
      first = create_account("discord")
      second = create_account("discord")
      now = DateTime.utc_now()
      assert {:ok, first} = Accounts.link_discord(first, @alice, now: now)
      assert {:ok, _} = Accounts.unlink_discord(first, now: now)

      assert {:error, {:cooldown, _}} =
               Accounts.link_discord(second, @alice, now: DateTime.add(now, 60, :second))

      later = DateTime.add(now, Accounts.discord_relink_cooldown_seconds() + 1, :second)
      assert {:ok, _} = Accounts.link_discord(second, @alice, now: later)
    end

    test "is a few days, a designed value" do
      assert Accounts.discord_relink_cooldown_seconds() == 72 * 3600
    end
  end

  test "the badge opt-out is stored on the account" do
    account = create_account("discord")
    assert {:ok, account} = Accounts.set_discord_badge_hidden(account, true)
    assert reload(account).discord_badge_hidden == true
    assert {:ok, account} = Accounts.set_discord_badge_hidden(account, false)
    assert reload(account).discord_badge_hidden == false
  end
end
