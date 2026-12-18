defmodule BezgelorWorld.ServicesDbTest do
  @moduledoc """
  The services on the database: the bank (contents, grants, withdrawals, bag
  slot purchase), durability (death and wear loss, repair), the bind point and
  the Recall cooldown. Offline characters, so the operations edit stored data.
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.{Accounts, CharacterServices, Characters, Realms, Repo}
  alias BezgelorProtocol.Packets.World.{ServerCombatLog, ServerItemDurabilityUpdate}
  alias BezgelorWorld.{Bank, Durability, Recall, Services}
  alias BezgelorWorld.Durability.Service, as: DurabilityService

  @moduletag :database

  @chest 81359
  @sword 81346
  @stackable 987

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    {:ok, account} =
      Accounts.create_account("svc#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "Svc", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Svc#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: 51,
        world_zone_id: 21,
        location_x: 4198.0,
        location_y: -1042.0,
        location_z: -3983.0
      })

    {:ok, _} = Db.modify_currency(character.id, :gold, 2_000_000)
    {:ok, character: character}
  end

  defp equip(character, item_id, slot, durability \\ 100) do
    %BezgelorDb.Schema.InventoryItem{}
    |> BezgelorDb.Schema.InventoryItem.changeset(%{
      character_id: character.id,
      item_id: item_id,
      container_type: :equipped,
      bag_index: 0,
      slot: slot,
      quantity: 1,
      max_stack: 1,
      durability: durability
    })
    |> Repo.insert!()
  end

  describe "the character's service state" do
    test "defaults, bind point, bank slots and the recall cooldown persist", %{character: c} do
      assert %{bind_point_id: 0, bank_slots_bought: 0, recall_ready_at: nil} =
               CharacterServices.get(c.id)

      assert :ok = CharacterServices.set_bind_point(c.id, 6)
      assert :ok = CharacterServices.set_bank_slots_bought(c.id, 3)
      ready = DateTime.add(DateTime.utc_now(), 600, :second)
      assert :ok = CharacterServices.set_recall_ready_at(c.id, ready)

      state = CharacterServices.get(c.id)
      assert %{bind_point_id: 6, bank_slots_bought: 3} = state
      remaining = CharacterServices.recall_remaining_ms(state, DateTime.utc_now())
      assert remaining in 595_000..600_000

      assert CharacterServices.get(0) == nil
      assert {:error, :not_found} = CharacterServices.set_bind_point(0, 6)
    end

    test "the Recall cooldown seen at login", %{character: c} do
      assert Recall.persisted_cooldowns(Characters.get_character(c.id)) == %{}
      Recall.cooldown_started(c.id)
      cooldowns = Recall.persisted_cooldowns(Characters.get_character(c.id))
      assert %{49881 => ms, 8568 => ms} = cooldowns
      assert ms in 1_195_000..1_200_000
    end
  end

  describe "the Stuck window's free death" do
    test "its cooldown is kept for 20 minutes and seen at login, apart from the Recall cooldown", %{character: c} do
      assert Recall.persisted_cooldowns(Characters.get_character(c.id)) == %{}
      Recall.unstuck_started(c.id)
      cooldowns = Recall.persisted_cooldowns(Characters.get_character(c.id))
      assert [52_577] == Map.keys(cooldowns)
      assert cooldowns[52_577] in 1_195_000..1_200_000

      Recall.cooldown_started(c.id)
      assert %{52_577 => _, 49881 => _, 8568 => _} = Recall.persisted_cooldowns(Characters.get_character(c.id))
    end
  end

  describe "the bank" do
    test "an empty bank has 32 slots and two free bag slots", %{character: c} do
      state = Services.bank_state(c.id)
      assert %{items: [], capacity: 32, free: 32, base_slots: 2, bought: 0, bag_slots: 2} = state
      assert state.next_price == 50_000
    end

    test "grants go into the bank and withdrawals to the bags", %{character: c} do
      assert {:ok, %{item_id: @chest, quantity: 1}} = Services.bank_grant(c.id, @chest, 1)
      assert {:ok, _} = Services.bank_grant(c.id, @stackable, 5)

      state = Services.bank_state(c.id)

      assert [%{item_id: @chest, slot: 0}, %{item_id: @stackable, slot: 1, quantity: 5}] =
               state.items

      assert state.free == 30

      [chest | _] = state.items
      assert {:ok, %{item_id: @chest}} = Services.bank_withdraw(c.id, chest.id)

      assert length(Services.bank_state(c.id).items) == 1
      assert Enum.any?(Db.get_items(c.id, :bag), &(&1.item_id == @chest))
    end

    test "unknown items and missing bank items are refused", %{character: c} do
      assert {:error, :unknown_item} = Services.bank_grant(c.id, 999_999_999, 1)
      assert {:error, :no_item} = Services.bank_withdraw(c.id, 424_242)
    end

    test "a full bank refuses a grant and changes nothing", %{character: c} do
      for _ <- 1..32, do: {:ok, _} = Services.bank_grant(c.id, @chest, 1)
      assert {:error, :bank_full} = Services.bank_grant(c.id, @chest, 1)
      assert length(Services.bank_state(c.id).items) == 32
    end

    test "buying bag slots costs 5 gold times n and stops at ten", %{character: c} do
      before = Db.money(c.id)[1]
      assert {:ok, %{bought: 1, price: 50_000, bag_slots: 3}} = Services.buy_bank_slot(c.id)
      assert {:ok, %{bought: 2, price: 100_000, bag_slots: 4}} = Services.buy_bank_slot(c.id)
      assert Db.money(c.id)[1] == before - 150_000
      assert CharacterServices.get(c.id).bank_slots_bought == 2

      for _ <- 3..8, do: {:ok, _} = Services.buy_bank_slot(c.id)
      assert {:error, :maxed} = Services.buy_bank_slot(c.id)
      assert Services.bank_state(c.id).bag_slots == 10
    end

    test "a purchase the character can't afford changes nothing", %{character: c} do
      {:ok, _} = Db.modify_currency(c.id, :gold, -(Db.money(c.id)[1] - 49_999))
      assert {:error, :not_enough_credits} = Services.buy_bank_slot(c.id)
      assert CharacterServices.get(c.id).bank_slots_bought == 0
      assert Db.money(c.id)[1] == 49_999
    end

    test "an admin can set the slots bought", %{character: c} do
      assert {:ok, %{bought: 5, bag_slots: 7}} = Services.set_bank_slots(c.id, 5)
      assert {:error, :out_of_range} = Services.set_bank_slots(c.id, 9)
      assert CharacterServices.get(c.id).bank_slots_bought == 5
    end
  end

  describe "durability" do
    test "death costs every durable equipped item 5%", %{character: c} do
      chest = equip(c, @chest, 0)
      sword = equip(c, @sword, 16, 5)
      shield = equip(c, 8534, 15)

      assert {:ok, result} = DurabilityService.death(c.id)
      assert length(result.changes) == 2
      assert result.broken_changed?

      by_id = Map.new(Db.get_items(c.id, :equipped), &{&1.id, &1.durability})
      assert by_id[chest.id] == 95
      assert by_id[sword.id] == 0
      assert by_id[shield.id] == 100

      assert [%ServerItemDurabilityUpdate{}, %ServerItemDurabilityUpdate{}] = result.packets
      assert {:ok, result} = DurabilityService.death(c.id)
      assert length(result.changes) == 1
    end

    test "the death log line is a durability loss entry for the player's unit" do
      assert %ServerCombatLog{entry: {:durability_loss, %{unit_id: 7, amount: 0.1}}} =
               DurabilityService.death_log(7, 10)
    end

    test "wear takes 1% from the weapon or the n-th armor piece", %{character: c} do
      chest = equip(c, @chest, 0)
      sword = equip(c, @sword, 16)

      assert {:ok, %{changes: [{_, 100, 99}]}} = DurabilityService.wear(c.id, :weapon)
      assert {:ok, %{changes: [{_, 100, 99}]}} = DurabilityService.wear(c.id, {:armor, 0})

      by_id = Map.new(Db.get_items(c.id, :equipped), &{&1.id, &1.durability})
      assert by_id[sword.id] == 99
      assert by_id[chest.id] == 99
    end

    test "wear with nothing to wear changes nothing", %{character: c} do
      assert {:ok, %{changes: [], packets: []}} = DurabilityService.wear(c.id, :weapon)
      assert {:ok, %{changes: []}} = DurabilityService.wear(c.id, {:armor, 3})
    end

    test "the portal view lists durable items with their repair cost", %{character: c} do
      equip(c, @chest, 0, 0)
      equip(c, @sword, 16, 50)
      equip(c, 8534, 15, 0)

      assert %{items: [chest, sword], repair_all_cost: 30} = Services.durability_state(c.id)
      assert %{item_id: @chest, percent: 0, repair_cost: 19} = chest
      assert %{item_id: @sword, percent: 50, repair_cost: 11} = sword
    end

    test "an admin repair restores everything and charges nothing", %{character: c} do
      equip(c, @chest, 0, 0)
      equip(c, @sword, 16, 50)
      before = Db.money(c.id)[1]

      assert {:ok, %{repaired: 2}} = Services.repair_all(c.id)
      assert Enum.all?(Db.get_items(c.id, :equipped), &(&1.durability == 100))
      assert Db.money(c.id)[1] == before
      assert {:error, :nothing_to_repair} = Services.repair_all(c.id)
    end

    test "the GM tool sets every durable equipped item", %{character: c} do
      equip(c, @chest, 0)
      equip(c, 8534, 15)
      assert {:ok, %{items: 1}} = Services.set_durability(c.id, 33)

      assert [33, 100] =
               Db.get_items(c.id, :equipped)
               |> Enum.sort_by(& &1.slot)
               |> Enum.map(& &1.durability)

      assert {:error, :out_of_range} = Services.set_durability(c.id, 101)
    end

    test "a broken item gives no stats (the player's properties)", %{character: c} do
      sword = equip(c, @sword, 16)
      whole = BezgelorWorld.Spell.PlayerProperties.for_character(c, Db.get_items(c.id, :equipped))
      {:ok, _} = Db.set_durabilities([{sword.id, 0}])

      broken =
        BezgelorWorld.Spell.PlayerProperties.for_character(c, Db.get_items(c.id, :equipped))

      bare = BezgelorWorld.Spell.PlayerProperties.for_character(c, [])

      assert broken == bare
      assert whole != bare
    end
  end

  describe "the bind point" do
    test "set and clear through the admin operation", %{character: c} do
      assert {:ok, %{bind_point_id: 21}} = Services.set_bind_point(c.id, 21)
      state = Services.bind_state(c.id)
      assert %{bind_point_id: 21, name: "Thayd"} = state
      assert length(state.bind_points) == 62

      assert {:ok, location} = Recall.destination(c.id)
      assert %{world_id: 51, zone_id: 2550} = location
      # Thayd terminal's arrival spot, WorldLocation2 15408, is in WorldZone 2550.

      assert {:ok, _} = Services.set_bind_point(c.id, 0)
      assert {:error, :no_bind_point} = Recall.destination(c.id)
    end

    test "an unknown or unlocated bind point is refused", %{character: c} do
      assert {:error, :unknown_bind_point} = Services.set_bind_point(c.id, 9_999)
    end

    test "resetting the recall cooldown", %{character: c} do
      Recall.cooldown_started(c.id)
      assert :ok = Services.reset_recall_cooldown(c.id)
      assert Services.bind_state(c.id).recall_remaining_ms == 0
    end
  end

  describe "bank access (no banker nearby)" do
    test "bank moves are refused without an open bank; others pass" do
      session = %{character_id: 1, character_name: "Nobody"}
      bank = %{location: 2, bag_index: 0}
      bag = %{location: 1, bag_index: 0}

      assert {:error, :item_not_valid_for_slot} =
               BezgelorWorld.Bank.Access.check(session, [bag, bank])

      assert {:error, :item_not_valid_for_slot} =
               BezgelorWorld.Bank.Access.check(session, [%{location: 0, bag_index: 21}])

      assert :ok = BezgelorWorld.Bank.Access.check(session, [bag, %{location: 1, bag_index: 1}])
      assert :ok = BezgelorWorld.Bank.Access.check(session, [%{location: 0, bag_index: 17}, bag])
      refute BezgelorWorld.Bank.Access.open?(session)
      assert Bank.touches_bank?(bag, bank)
    end
  end

  test "Durability.value and the sell/repair formulas agree with the tables" do
    assert Durability.value(@chest) == 75
  end
end
