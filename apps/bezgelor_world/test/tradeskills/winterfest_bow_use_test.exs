defmodule BezgelorWorld.Crafting.WinterfestBowUseTest do
  @moduledoc """
  A Proto-Bow (85102 to 85107) from a Proto-Bow Collection is used in a real zone instance: ClientItemUse
  casts its ItemSpecial's spell and the bow is used up when the cast executes (the pattern of
  `BezgelorWorld.Handler.ItemUseHandlerTest`).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Inventory, Realms, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.ItemUseHandler
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # the six Proto-Bows and the Winterfest Cider (85114, from the Promotional Pack)
  @bows [85_102, 85_103, 85_104, 85_105, 85_106, 85_107, 85_114]

  setup do
    {:ok, account} =
      Accounts.create_account("bow#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "BowRealm", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Bowuser#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 1
      })

    for {bow, slot} <- Enum.with_index(@bows) do
      {:ok, _} =
        %InventoryItem{}
        |> InventoryItem.changeset(%{
          character_id: character.id,
          item_id: bow,
          container_type: :bag,
          bag_index: 0,
          slot: slot,
          quantity: 1,
          max_stack: 100
        })
        |> Repo.insert()
    end

    world_id = 940_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 1,
      position: {0.0, 0.0, 0.0}
    }

    :ok =
      Instance.enter(
        {world_id, 1},
        entity,
        Map.put(character, :appearance, nil),
        fake_connection()
      )

    state = %{
      session_data: %{
        character_id: character.id,
        world_id: world_id,
        instance_id: 1,
        entity_guid: guid
      }
    }

    {:ok, character: character, state: state}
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

  defp use_packet(casting_id, slot) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(casting_id)
    |> PacketWriter.write_bits(1, 9)
    |> PacketWriter.write_uint32(slot)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_bits(0, 9)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_float32(1.0)
    |> PacketWriter.write_float32(2.0)
    |> PacketWriter.write_float32(3.0)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  test "each Proto-Bow and the Winterfest Cider cast its spell and is used up", %{
    character: character,
    state: state
  } do
    for {bow, slot} <- Enum.with_index(@bows) do
      assert %{item_id: ^bow} = Enum.find(Inventory.get_items(character.id), &(&1.item_id == bow))

      assert {:ok, _} = ItemUseHandler.handle(use_packet(100 + slot, slot), state) |> normalise()
      seen = until_go()
      assert :server_spell_go in seen, "bow #{bow}: sent #{inspect(seen)}"

      assert Enum.find(Inventory.get_items(character.id), &(&1.item_id == bow)) == nil,
             "bow #{bow} was not used up"
    end
  end

  # A drink may cast for some seconds: collect what the zone sends until the spell goes, then what follows
  defp until_go do
    receive do
      {:sent, :server_spell_go, _} -> [:server_spell_go | drain()]
      {:sent, op, _} -> [op | until_go()]
    after
      8_000 -> []
    end
  end

  defp drain do
    receive do
      {:sent, op, _} -> [op | drain()]
    after
      700 -> []
    end
  end

  defp normalise({:reply_multi_world_encrypted, _packets, state}), do: {:ok, state}
  defp normalise({:ok, state}), do: {:ok, state}
end
