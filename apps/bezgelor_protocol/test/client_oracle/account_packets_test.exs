defmodule BezgelorProtocol.ClientOracle.AccountPacketsTest do
  @moduledoc """
  The account layer's packets (currencies, entitlements, generic unlocks, the
  account inventory and its pending items), checked against the client's
  parser: each is accepted whole and rejected when cut short.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    ServerAccountCurrencyGrant,
    ServerAccountEntitlement,
    ServerAccountItemAdd,
    ServerAccountItemCooldownSet,
    ServerAccountItemCooldowns,
    ServerAccountItemRemove,
    ServerAccountItems,
    ServerAccountOperationResult,
    ServerEntitlement,
    ServerGenericUnlockAccount,
    ServerGenericUnlockResult,
    ServerOmnibitsWeeklyBonus,
    ServerPendingAccountItemAdd,
    ServerPendingAccountItemGroupRemove,
    ServerPendingAccountItemRemove,
    ServerPendingAccountItemsAdd,
    ServerPendingAccountItemsClear
  }

  defp cut(payload), do: binary_part(payload, 0, byte_size(payload) - 1)

  defp check(opcode, module, packet) do
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(opcode, payload)

    if payload != <<>> do
      assert {:error, _} = ClientOracle.accepts?(opcode, cut(payload))
    end

    payload
  end

  defp item(id, account_item_id, character_id \\ 0),
    do: %{id: id, account_item_id: account_item_id, character_id: character_id}

  test "ServerAccountCurrencyGrant (type, new balance, two bonuses)" do
    payload =
      check(:server_account_currency_grant, ServerAccountCurrencyGrant, %ServerAccountCurrencyGrant{
        type: 9,
        new_amount: 25,
        signature_bonus: 1,
        essence_bonus: 2
      })

    # 5 + 3 * 64 bits
    assert byte_size(payload) == 25
  end

  test "ServerAccountEntitlement" do
    check(:server_account_entitlement, ServerAccountEntitlement, %ServerAccountEntitlement{entitlement_id: 36, count: 100})
  end

  test "ServerEntitlement (character)" do
    check(:server_entitlement, ServerEntitlement, %ServerEntitlement{entitlement: 3, count: 6})
  end

  test "ServerAccountOperationResult" do
    check(:server_account_operation_result, ServerAccountOperationResult, %ServerAccountOperationResult{
      operation: 3,
      result: 6
    })
  end

  test "ServerGenericUnlockAccount" do
    check(:server_generic_unlock_account, ServerGenericUnlockAccount, %ServerGenericUnlockAccount{entry_id: 101})
  end

  test "ServerGenericUnlockResult, every result" do
    for result <- [:already_unlocked, :granted, :invalid, :partial_unlock] do
      check(:server_generic_unlock_result, ServerGenericUnlockResult, %ServerGenericUnlockResult{result: result})
    end
  end

  test "ServerAccountItems: empty and with items (one bound to a character)" do
    check(:server_account_items, ServerAccountItems, %ServerAccountItems{items: []})

    payload =
      check(:server_account_items, ServerAccountItems, %ServerAccountItems{
        items: [item(1, 165), item(2, 85, 0xDEADBEEF), item(3, 579)]
      })

    # count + 3 * 180 bits
    assert byte_size(payload) == div(32 + 3 * 180 + 7, 8)
  end

  test "ServerAccountItemAdd / Remove" do
    payload = check(:server_account_item_add, ServerAccountItemAdd, %ServerAccountItemAdd{item: item(7, 165, 42)})
    assert byte_size(payload) == 23
    check(:server_account_item_remove, ServerAccountItemRemove, %ServerAccountItemRemove{id: 7})
  end

  test "pending account items: list, one, remove, group remove, clear" do
    pending = %{transaction_id: "89d2a447-df3c-4c3c-a135-d4eb8dfa4fd7", account_item_id: 165, group_id: 3, giftable: true}

    check(:server_pending_account_items_add, ServerPendingAccountItemsAdd, %ServerPendingAccountItemsAdd{
      items: [pending, %{pending | giftable: false, transaction_id: "x"}]
    })

    check(:server_pending_account_items_add, ServerPendingAccountItemsAdd, %ServerPendingAccountItemsAdd{items: []})
    check(:server_pending_account_item_add, ServerPendingAccountItemAdd, %ServerPendingAccountItemAdd{item: pending})

    check(:server_pending_account_item_remove, ServerPendingAccountItemRemove, %ServerPendingAccountItemRemove{
      transaction_id: pending.transaction_id,
      redeemed: true
    })

    check(:server_pending_account_item_group_remove, ServerPendingAccountItemGroupRemove, %ServerPendingAccountItemGroupRemove{
      group_id: 3
    })

    check(:server_pending_account_items_clear, ServerPendingAccountItemsClear, %ServerPendingAccountItemsClear{})
  end

  test "ServerOmnibitsWeeklyBonus: one uint32" do
    payload = check(:server_omnibits_weekly_bonus, ServerOmnibitsWeeklyBonus, %ServerOmnibitsWeeklyBonus{earned: 99_881})
    assert payload == <<99_881::little-32>>
  end

  test "account item cooldowns" do
    check(:server_account_item_cooldowns, ServerAccountItemCooldowns, %ServerAccountItemCooldowns{cooldowns: [{1, 3600}, {3, 5}]})
    check(:server_account_item_cooldown_set, ServerAccountItemCooldownSet, %ServerAccountItemCooldownSet{group_id: 1, seconds: 60})
  end
end
