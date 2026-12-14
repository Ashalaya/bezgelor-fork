defmodule BezgelorWorld.Appearance.CostumesTest do
  @moduledoc """
  The wardrobe over the database: saving (checks and charge), wearing, unlocking
  and forgetting items (NexusForever CostumeManager, with the charge it leaves as
  a TODO).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Costumes, Inventory}
  alias BezgelorWorld.Account.{Currencies, Unlocks}
  alias BezgelorWorld.Account.Entitlements, as: AccountEntitlements
  alias BezgelorWorld.Appearance.CostumeRules
  alias BezgelorWorld.Appearance.Costumes, as: Wardrobe

  alias BezgelorProtocol.Packets.World.{
    ServerAccountCurrencyGrant,
    ServerCombatReward,
    ServerCostume,
    ServerCostumeItemUnlock,
    ServerCostumeSaveResult
  }

  # Chest (ItemSlot 1, display 3954 with 3 dye channels), legs (2), feet (5) and a weapon (20).
  @chest 1
  @legs 1128
  @feet 1129
  @weapon 39208
  # A chest (ItemSlot 1) whose display, 1743, has no dye channels.
  @undyeable_chest 7241
  # GenericUnlockEntry 1 unlocks DyeColorRamp 7 (rampIndex 6, cost multiplier 0.35); entry 3 ramp 45 (index 44).
  @ramp_a 7
  @ramp_b 45

  setup do
    {account, character} = account_with_character()
    :ok = BezgelorDb.Characters.set_experience(character.id, 1000, 10)
    character = BezgelorDb.Characters.get_character(account.id, character.id)
    ctx = %{account_id: account.id, character_id: character.id, character: character}
    {:ok, account: account, character: character, ctx: ctx}
  end

  defp unlock_items(ctx, items) do
    for item <- items, do: Wardrobe.unlock_item_id(ctx, item, free: true)
  end

  defp credits(ctx, amount), do: {:ok, _} = Inventory.modify_currency(ctx.character_id, :gold, amount)
  defp credits_of(ctx), do: Inventory.get_currency(ctx.character_id, :gold)

  # Put `item_id` in the equipped chest slot (EquippedItem 0), replacing what is there.
  defp equip_chest(ctx, item_id) do
    Inventory.remove_item_at(ctx.character_id, :equipped, 0, 0)
    {:ok, [item]} = Inventory.add_item(ctx.character_id, item_id, 1)
    {:ok, _} = Inventory.move_item(item, :equipped, 0, 0)
  end

  defp empty_part, do: %{item2_id: 0, dye_ramp_ids: [0, 0, 0]}

  # A save request: `parts` maps a costume slot to an override of the empty part.
  defp request(parts \\ %{}, opts \\ []) do
    %{
      index: Keyword.get(opts, :index, 0),
      type: Keyword.get(opts, :type, 0),
      mannequin_decor_id: 0,
      parts: for(slot <- 0..6, do: Map.get(parts, slot, empty_part())),
      visibility_mask: Keyword.get(opts, :mask, 0xFFFFFFFF),
      use_service_token: Keyword.get(opts, :tokens, false)
    }
  end

  defp result_of(packets), do: Enum.find(packets, &match?(%ServerCostumeSaveResult{}, &1)).result

  describe "save" do
    test "stores an undyed costume of unlocked items, free", %{ctx: ctx} do
      unlock_items(ctx, [@chest, @legs])
      credits(ctx, 1000)

      {packets, effects} =
        Wardrobe.save(ctx, request(%{0 => %{item2_id: @chest, dye_ramp_ids: [0, 0, 0]}, 1 => %{item2_id: @legs, dye_ramp_ids: [0, 0, 0]}}))

      assert [%ServerCostume{costume: costume, type: 0}, %ServerCostumeSaveResult{index: 0, result: :saved}] = packets
      assert costume.items[0] == %{item2_id: @chest, dye_data: 0}
      assert costume.items[1].item2_id == @legs
      assert costume.visibility_mask == 0xFFFFFFFF
      assert effects == []
      assert credits_of(ctx) == 1000
      assert Costumes.get(ctx.character_id, 0) == costume
    end

    test "the visibility mask is stored", %{ctx: ctx} do
      {_, _} = Wardrobe.save(ctx, request(%{}, mask: 0b0101))
      assert Costumes.get(ctx.character_id, 0).visibility_mask == 5
    end

    test "dyes are priced by what changed and paid in credits", %{ctx: ctx, account: account} do
      unlock_items(ctx, [@chest])
      Unlocks.unlock(account.id, 1)
      credits(ctx, 1000)

      # level 10 chest, channel 0, ramp multiplier 0.35: ceil(384 * 0.35) = 135
      cost = CostumeRules.channel_cost(10, 1, 0, 0.35)
      assert cost == 135

      {packets, effects} = Wardrobe.save(ctx, request(%{0 => %{item2_id: @chest, dye_ramp_ids: [@ramp_a, 0, 0]}}))

      assert result_of(packets) == :saved
      assert [%ServerCombatReward{} = paid | _] = packets
      assert paid.__struct__ == ServerCombatReward
      assert effects == [:currency_changed]
      assert credits_of(ctx) == 1000 - cost

      stored = Costumes.get(ctx.character_id, 0)
      assert BezgelorProtocol.Appearance.unpack_dye_data(stored.items[0].dye_data) == [6, 0, 0]
    end

    test "saving the same dyes again is free; changing one channel charges only that channel", %{ctx: ctx, account: account} do
      unlock_items(ctx, [@chest])
      Unlocks.unlock(account.id, 1)
      Unlocks.unlock(account.id, 3)
      credits(ctx, 5000)

      part = %{item2_id: @chest, dye_ramp_ids: [@ramp_a, 0, 0]}
      Wardrobe.save(ctx, request(%{0 => part}))
      after_first = credits_of(ctx)

      {packets, _} = Wardrobe.save(ctx, request(%{0 => part}))
      assert result_of(packets) == :saved
      assert credits_of(ctx) == after_first

      # channel 1 gets ramp 45 (multiplier 0.75): ceil(256 * 0.75)
      {_, _} = Wardrobe.save(ctx, request(%{0 => %{part | dye_ramp_ids: [@ramp_a, @ramp_b, 0]}}))
      assert credits_of(ctx) == after_first - CostumeRules.channel_cost(10, 1, 1, 0.75)
    end

    test "removing a dye is free", %{ctx: ctx, account: account} do
      unlock_items(ctx, [@chest])
      Unlocks.unlock(account.id, 1)
      credits(ctx, 1000)
      Wardrobe.save(ctx, request(%{0 => %{item2_id: @chest, dye_ramp_ids: [@ramp_a, 0, 0]}}))
      left = credits_of(ctx)

      {packets, _} = Wardrobe.save(ctx, request(%{0 => %{item2_id: @chest, dye_ramp_ids: [0, 0, 0]}}))
      assert result_of(packets) == :saved
      assert credits_of(ctx) == left
      assert Costumes.get(ctx.character_id, 0).items[0].dye_data == 0
    end

    test "not enough credits: InsufficientFunds and nothing is saved", %{ctx: ctx, account: account} do
      unlock_items(ctx, [@chest])
      Unlocks.unlock(account.id, 1)

      {packets, _} = Wardrobe.save(ctx, request(%{0 => %{item2_id: @chest, dye_ramp_ids: [@ramp_a, 0, 0]}}))
      assert [%ServerCostumeSaveResult{result: :insufficient_funds}] = packets
      assert Costumes.get(ctx.character_id, 0) == nil
    end

    test "service tokens pay a flat 10 and credits are left alone", %{ctx: ctx, account: account} do
      unlock_items(ctx, [@chest])
      Unlocks.unlock(account.id, 1)
      credits(ctx, 50)
      Currencies.grant(account.id, 9, 25, "test")

      {packets, _} =
        Wardrobe.save(ctx, request(%{0 => %{item2_id: @chest, dye_ramp_ids: [@ramp_a, 0, 0]}}, tokens: true))

      assert result_of(packets) == :saved
      assert [%ServerAccountCurrencyGrant{type: 9, new_amount: 15} | _] = packets
      assert credits_of(ctx) == 50
      assert Currencies.balances(account.id) == %{9 => 15}
    end

    test "without tokens the save is refused with NotEnoughTokens", %{ctx: ctx, account: account} do
      unlock_items(ctx, [@chest])
      Unlocks.unlock(account.id, 1)
      Currencies.grant(account.id, 9, 9, "test")

      {packets, _} =
        Wardrobe.save(ctx, request(%{0 => %{item2_id: @chest, dye_ramp_ids: [@ramp_a, 0, 0]}}, tokens: true))

      assert [%ServerCostumeSaveResult{result: :not_enough_tokens}] = packets
      assert Currencies.balances(account.id) == %{9 => 9}
    end

    test "tokens are only charged when a dye is charged", %{ctx: ctx, account: account} do
      unlock_items(ctx, [@chest])
      Currencies.grant(account.id, 9, 3, "test")
      {packets, _} = Wardrobe.save(ctx, request(%{0 => %{item2_id: @chest, dye_ramp_ids: [0, 0, 0]}}, tokens: true))
      assert result_of(packets) == :saved
      assert Currencies.balances(account.id) == %{9 => 3}
    end

    test "dyeing a weapon is free", %{ctx: ctx, account: account} do
      unlock_items(ctx, [@weapon])
      Unlocks.unlock(account.id, 1)
      {packets, _} = Wardrobe.save(ctx, request(%{6 => %{item2_id: @weapon, dye_ramp_ids: [@ramp_a, 0, 0]}}))
      assert result_of(packets) == :saved
    end

    # The client builds the costume it re-sends from the saved one: a slot with no
    # costume item keeps its saved dyes, and the editor disables the channels the
    # equipped piece lacks, so such a dye can't be removed. Changing the gear under
    # it must not make every later save fail with InvalidDye.
    test "a saved dye on an empty slot doesn't block saves once the gear under it changes", %{ctx: ctx, account: account} do
      unlock_items(ctx, [@legs])
      Unlocks.unlock(account.id, 1)
      Unlocks.unlock(account.id, 3)
      credits(ctx, 1000)
      equip_chest(ctx, @chest)

      kept = %{item2_id: 0, dye_ramp_ids: [@ramp_a, 0, 0]}
      {packets, _} = Wardrobe.save(ctx, request(%{0 => kept}))
      assert result_of(packets) == :saved
      left = credits_of(ctx)

      # a chest whose display has no dye channels
      equip_chest(ctx, @undyeable_chest)

      {packets, _} = Wardrobe.save(ctx, request(%{0 => kept, 1 => %{item2_id: @legs, dye_ramp_ids: [0, 0, 0]}}))
      assert result_of(packets) == :saved
      assert credits_of(ctx) == left
      stored = Costumes.get(ctx.character_id, 0)
      assert stored.items[1].item2_id == @legs
      assert BezgelorProtocol.Appearance.unpack_dye_data(stored.items[0].dye_data) == [6, 0, 0]

      # nothing equipped under it at all
      {:ok, _} = Inventory.remove_item_at(ctx.character_id, :equipped, 0, 0)
      {packets, _} = Wardrobe.save(ctx, request(%{0 => kept}))
      assert result_of(packets) == :saved

      # a new dye on a channel the piece lacks is still refused
      {packets, _} = Wardrobe.save(ctx, request(%{0 => %{kept | dye_ramp_ids: [@ramp_b, 0, 0]}}))
      assert [%{result: :invalid_dye}] = packets
      assert credits_of(ctx) == left
    end

    test "saving the worn costume asks for new visuals", %{ctx: ctx} do
      Costumes.set_active(ctx.character_id, 0)
      {_, effects} = Wardrobe.save(ctx, request())
      assert :visuals_changed in effects
    end
  end

  describe "save refusals" do
    test "an index outside 0-11", %{ctx: ctx} do
      assert [%{result: :invalid_costume_index}] = elem(Wardrobe.save(ctx, request(%{}, index: 12)), 0)
    end

    test "an index beyond the character's slots (4 by default)", %{ctx: ctx} do
      assert [%{result: :costume_index_not_unlocked, index: 4}] = elem(Wardrobe.save(ctx, request(%{}, index: 4)), 0)
      assert {:ok, 2, _} = AccountEntitlements.add(ctx, 3, 2)
      assert Wardrobe.cap(ctx) == 6
      assert result_of(elem(Wardrobe.save(ctx, request(%{}, index: 4)), 0)) == :saved
    end

    test "a mannequin costume isn't supported", %{ctx: ctx} do
      assert [%{result: :unknown_mannequin_error}] = elem(Wardrobe.save(ctx, request(%{}, type: 1)), 0)
    end

    test "an item that isn't unlocked", %{ctx: ctx} do
      {packets, _} = Wardrobe.save(ctx, request(%{0 => %{item2_id: @chest, dye_ramp_ids: [0, 0, 0]}}))
      assert [%{result: :item_not_unlocked}] = packets
    end

    test "an item the table doesn't have", %{ctx: ctx} do
      {packets, _} = Wardrobe.save(ctx, request(%{0 => %{item2_id: 9_999_999, dye_ramp_ids: [0, 0, 0]}}))
      assert [%{result: :invalid_item}] = packets
    end

    test "an item in the wrong slot is unusable", %{ctx: ctx} do
      unlock_items(ctx, [@legs])
      {packets, _} = Wardrobe.save(ctx, request(%{0 => %{item2_id: @legs, dye_ramp_ids: [0, 0, 0]}}))
      assert [%{result: :unusable_item}] = packets
    end

    test "a dye the account hasn't unlocked", %{ctx: ctx} do
      unlock_items(ctx, [@chest])
      credits(ctx, 1000)
      {packets, _} = Wardrobe.save(ctx, request(%{0 => %{item2_id: @chest, dye_ramp_ids: [@ramp_a, 0, 0]}}))
      assert [%{result: :dye_not_unlocked}] = packets
      assert credits_of(ctx) == 1000
    end

    test "a dye on an item without that channel, or a ramp that doesn't exist", %{ctx: ctx, account: account} do
      unlock_items(ctx, [@chest])
      Unlocks.unlock(account.id, 1)
      {packets, _} = Wardrobe.save(ctx, request(%{0 => %{item2_id: @chest, dye_ramp_ids: [999_999, 0, 0]}}))
      assert [%{result: :invalid_dye}] = packets

      # nothing is equipped in the head slot, so there is nothing to dye
      {packets, _} = Wardrobe.save(ctx, request(%{2 => %{item2_id: 0, dye_ramp_ids: [@ramp_a, 0, 0]}}))
      assert [%{result: :invalid_dye}] = packets
    end

    test "a refused save stores nothing", %{ctx: ctx} do
      Wardrobe.save(ctx, request(%{0 => %{item2_id: @chest, dye_ramp_ids: [0, 0, 0]}}))
      assert Costumes.list(ctx.character_id) == []
    end
  end

  describe "wear" do
    test "wearing stores the index and asks for new visuals", %{ctx: ctx} do
      assert {:ok, [:visuals_changed]} = Wardrobe.wear(ctx, 1, nil, 100_000)
      assert Costumes.active_index(ctx.character_id) == 1
      assert {:ok, [:visuals_changed]} = Wardrobe.wear(ctx, -1, 100_000, 200_000)
      assert Costumes.active_index(ctx.character_id) == -1
    end

    test "not twice within 15 seconds", %{ctx: ctx} do
      {:ok, _} = Wardrobe.wear(ctx, 1, nil, 100_000)
      assert {:error, :too_soon} = Wardrobe.wear(ctx, 2, 100_000, 114_999)
      assert Costumes.active_index(ctx.character_id) == 1
      assert {:ok, _} = Wardrobe.wear(ctx, 2, 100_000, 115_000)
    end

    test "only costumes the character has slots for", %{ctx: ctx} do
      assert {:error, :not_unlocked} = Wardrobe.wear(ctx, 4, nil, 0)
      assert {:error, :invalid_index} = Wardrobe.wear(ctx, 12, nil, 0)
      assert {:error, :invalid_index} = Wardrobe.wear(ctx, -2, nil, 0)
    end

    test "the costume already worn is not a change", %{ctx: ctx} do
      {:ok, _} = Wardrobe.wear(ctx, 2, nil, 0)
      assert {:error, :already_worn} = Wardrobe.wear(ctx, 2, nil, 99_999_999)
    end
  end

  describe "unlocking and forgetting items" do
    test "unlocking charges 75 copper per item level", %{ctx: ctx, account: account} do
      credits(ctx, 10_000)
      {:ok, item} = BezgelorData.Store.get(:items, @chest)
      cost = CostumeRules.unlock_cost(item.power_level)

      {packets, effects} = Wardrobe.unlock_item_id(ctx, @chest)
      assert [%ServerCombatReward{}, %ServerCostumeItemUnlock{item2_id: @chest, result: :unlock_success}] = packets
      assert effects == [:currency_changed]
      assert credits_of(ctx) == 10_000 - cost
      assert Costumes.unlocked?(account.id, @chest)
    end

    test "without the credits it is refused", %{ctx: ctx, account: account} do
      assert {[%ServerCostumeItemUnlock{result: :insufficient_credits}], []} = Wardrobe.unlock_item_id(ctx, @chest)
      refute Costumes.unlocked?(account.id, @chest)
    end

    test "known items, bad items, and full wardrobes", %{ctx: ctx, account: account} do
      Wardrobe.unlock_item_id(ctx, @chest, free: true)
      assert {[%ServerCostumeItemUnlock{result: :already_known}], []} = Wardrobe.unlock_item_id(ctx, @chest, free: true)
      assert {[%ServerCostumeItemUnlock{result: :invalid_item}], []} = Wardrobe.unlock_item_id(ctx, 9_999_999, free: true)
      # a gadget can't be in a costume
      assert {[%ServerCostumeItemUnlock{result: :invalid_item}], []} = Wardrobe.unlock_item_id(ctx, 565, free: true)

      # fill the wardrobe to the cap (350)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      rows =
        for id <- 1_000_001..1_000_349, do: %{account_id: account.id, item_id: id, inserted_at: now}

      BezgelorDb.Repo.insert_all(BezgelorDb.Schema.AccountCostumeUnlock, rows)
      assert {[%ServerCostumeItemUnlock{result: :out_of_space}], []} = Wardrobe.unlock_item_id(ctx, @legs, free: true)
    end

    test "the AdditionalCostumeUnlocks entitlement raises the cap", %{ctx: ctx} do
      assert Wardrobe.unlock_cap(ctx) == 350
      {:ok, _, _} = AccountEntitlements.add(ctx, 36, 50)
      assert Wardrobe.unlock_cap(ctx) == 400
    end

    test "forgetting removes the unlock", %{ctx: ctx, account: account} do
      Wardrobe.unlock_item_id(ctx, @chest, free: true)
      assert {[%ServerCostumeItemUnlock{result: :forget_item_success}], []} = Wardrobe.forget_item(ctx, @chest)
      refute Costumes.unlocked?(account.id, @chest)
      assert {[%ServerCostumeItemUnlock{result: :forget_item_failed}], []} = Wardrobe.forget_item(ctx, @chest)
      assert {[%ServerCostumeItemUnlock{result: :invalid_item}], []} = Wardrobe.forget_item(ctx, 9_999_999)
    end

    test "an item in a saved costume can't be forgotten", %{ctx: ctx} do
      Wardrobe.unlock_item_id(ctx, @chest, free: true)
      Wardrobe.save(ctx, request(%{0 => %{item2_id: @chest, dye_ramp_ids: [0, 0, 0]}}))
      assert {[%ServerCostumeItemUnlock{result: :item_in_use}], []} = Wardrobe.forget_item(ctx, @chest)
    end

    test "an item from the bags unlocks by its location", %{ctx: ctx, account: account} do
      model = BezgelorWorld.Inventory.load(ctx.character_id)
      {:ok, model} = BezgelorWorld.Inventory.create(model, @feet, 1)
      {:ok, _} = BezgelorWorld.Inventory.commit(model)
      credits(ctx, 100_000)

      {packets, _} = Wardrobe.unlock_item(ctx, 1, 0)
      assert Enum.any?(packets, &match?(%ServerCostumeItemUnlock{item2_id: @feet, result: :unlock_success}, &1))
      assert Costumes.unlocked?(account.id, @feet)

      assert {[%ServerCostumeItemUnlock{item2_id: 0, result: :invalid_item}], []} = Wardrobe.unlock_item(ctx, 1, 15)
    end
  end
end
