defmodule BezgelorWorld.Quest.StarterItemBagsTest do
  @moduledoc """
  The starter item of Motherly Love (4975, item 12662) in a player's bags (`Quest.StarterItems`):

    * a player who accepted the quest while the item was kept has it taken when the bags change;
    * abandoning gives it back once: not again when it is still held, by mail when the bags are full.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 1]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Mail, Realms}
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Quest.{MemoryStore, StarterItems}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @quest 4975
  @item 12_662
  # An item with no use spell and no quest: a filler for the bags.
  @filler 17_581

  setup do
    {:ok, account} =
      Accounts.create_account("starterbags#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "R", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Eggs#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 51,
        world_zone_id: 1
      })

    world_id = 960_000 + System.unique_integer([:positive])
    zone = {world_id, 1}
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    MemoryStore.save_quest(character.id, %{
      id: @quest,
      state: 1,
      flags: 0,
      objectives: [0, 0, 0, 0],
      reset: nil
    })

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(character.id)
    end)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 18,
      position: {1000.0, -800.0, 1000.0},
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    char = %{id: character.id, class: 1, race: 1, level: 18, total_xp: 0, faction_id: 167}
    :ok = Instance.enter(zone, entity, char, fake_connection())

    {:ok, character: character, zone: zone, guid: guid}
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp give(character, item_id) do
    {:ok, model} = Inventory.create(Inventory.load(character.id), item_id, 1, :quest)
    {:ok, _} = Inventory.commit(model)
  end

  defp count(character, item_id) do
    for i <- BezgelorDb.Inventory.get_items(character.id, :bag), i.item_id == item_id, reduce: 0 do
      acc -> acc + i.quantity
    end
  end

  defp fill_bags(character, model \\ nil) do
    model = model || Inventory.load(character.id)

    case Inventory.create(model, @filler, 1, :loot) do
      {:ok, model} -> fill_bags(character, model)
      {:error, :item_inventory_full} -> {:ok, _} = Inventory.commit(model)
    end
  end

  defp mailed_items(character) do
    for mail <- Mail.list_all(character.id), a <- mail.attachments, do: a.item_id
  end

  test "the rule reads Motherly Love only" do
    assert StarterItems.by_quest() == %{@quest => [@item]}
  end

  test "a player who holds the item with the quest taken has it taken", %{
    character: character,
    zone: zone,
    guid: guid
  } do
    give(character, @item)
    assert count(character, @item) == 1

    Instance.items_changed(zone, guid, :all)
    wait_until(fn -> count(character, @item) == 0 end)
  end

  test "with the switch off the item stays", %{character: character, zone: zone, guid: guid} do
    give(character, @item)
    Instance.items_changed(zone, guid, :all)
    Process.sleep(300)
    assert count(character, @item) == 1
  end

  test "abandoning gives the item back", %{character: character, zone: zone, guid: guid} do
    Instance.quest_abandon(zone, guid, @quest)
    wait_until(fn -> count(character, @item) == 1 end)
    assert mailed_items(character) == []
  end

  test "abandoning with the item still held gives no second one", %{
    character: character,
    zone: zone,
    guid: guid
  } do
    give(character, @item)
    Instance.quest_abandon(zone, guid, @quest)
    wait_until(fn -> MemoryStore.dump(character.id) |> get_in([:quests, @quest]) == nil end)
    assert count(character, @item) == 1
    assert mailed_items(character) == []
  end

  test "abandoning with the bags full mails the item", %{
    character: character,
    zone: zone,
    guid: guid
  } do
    fill_bags(character)
    Instance.quest_abandon(zone, guid, @quest)
    wait_until(fn -> @item in mailed_items(character) end)
    assert count(character, @item) == 0
  end

  test "abandoning with the switch off gives nothing", %{
    character: character,
    zone: zone,
    guid: guid
  } do
    Instance.quest_abandon(zone, guid, @quest)
    wait_until(fn -> MemoryStore.dump(character.id) |> get_in([:quests, @quest]) == nil end)
    assert count(character, @item) == 0
    assert mailed_items(character) == []
  end
end
