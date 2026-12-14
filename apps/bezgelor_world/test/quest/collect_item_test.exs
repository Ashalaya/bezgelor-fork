defmodule BezgelorWorld.Quest.CollectItemTest do
  @moduledoc """
  CollectItem (4) in a zone instance with a real inventory (database): "By
  Leaps and Bounds" (3777) asks for 8 Pure Loftite Fragments (6998), which
  Loftite Crystals (13120, the objective's TargetGroup 7534) drop when
  destroyed. The objective counts the fragments in the bags; turning the
  quest in takes them.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.Quest.{MemoryStore, Relations}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @quest 3777
  @fragment 6998
  @crystal 13120
  @pos {1000.0, -800.0, 1000.0}

  setup do

    {:ok, account} =
      Accounts.create_account("collect#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "R", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Collector#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 51,
        world_zone_id: 1
      })

    world_id = 960_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(character.id)
    end)

    {:ok, character: character, zone: {world_id, 1}}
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

  defp spawn_creature(zone, creature_id, health, faction \\ 171) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, @pos)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: health}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: faction, faction2: faction, entity_type: 0})
      end)

    guid
  end

  defp receive_packet(opcode, timeout \\ 2_000) do
    assert_receive {:sent, ^opcode, data}, timeout
    if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data))
    data
  end

  defp objective_update do
    data = receive_packet(:server_quest_objective_update)
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, completed, _} = PacketReader.read_uint32(r)
    {quest_id, index, completed}
  end

  defp fragments(character_id) do
    for %{item_id: @fragment, quantity: q} <- BezgelorDb.Inventory.get_items(character_id),
        reduce: 0,
        do: (acc -> acc + q)
  end

  test "fragments drop from crystals, count in the bags, and are handed in", %{
    character: character,
    zone: zone
  } do
    # Accepted; the first two (sequential) objectives done.
    MemoryStore.save_quest(character.id, %{id: @quest, state: 1, flags: 2, objectives: [1, 1, 0], reset: nil})

    player = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: 6,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    char = %{id: character.id, class: 1, race: 1, level: 6, total_xp: 5000, faction_id: 167}
    :ok = Instance.enter(zone, player, char, fake_connection())
    guid = player.guid

    # A creature that isn't in TargetGroup 7534 drops no fragment.
    other = spawn_creature(zone, 11945, 5)
    {:ok, :killed, _} = Instance.damage_creature(zone, other, guid, 5)
    refute_receive {:sent, :server_quest_objective_update, _}, 300

    for n <- 1..8 do
      crystal = spawn_creature(zone, @crystal, 5)
      {:ok, :killed, _} = Instance.damage_creature(zone, crystal, guid, 5)
      assert {@quest, 2, ^n} = objective_update()
    end

    assert fragments(character.id) == 8

    # The objective is full: the next crystal drops nothing.
    crystal = spawn_creature(zone, @crystal, 5)
    {:ok, :killed, _} = Instance.damage_creature(zone, crystal, guid, 5)
    refute_receive {:sent, :server_quest_objective_update, _}, 300
    assert fragments(character.id) == 8

    # Achieved; turn in at a receiver: the fragments are taken.
    [receiver | _] = Relations.receivers(@quest)
    spawn_creature(zone, receiver, 1000)
    Instance.quest_complete(zone, guid, @quest, 0, false)
    receive_packet(:server_item_delete, 3_000)
    Process.sleep(200)
    assert fragments(character.id) == 0
    assert MemoryStore.dump(character.id).quests[@quest].state == 3
  end

  test "the crystals as spawned (faction 219, not attackable) give their fragment when collected", %{
    character: character,
    zone: zone
  } do
    # Found by the day-one run: the real crystals can't be killed, so a
    # kill-only drop never came ("collect ... by jumping through it").
    MemoryStore.save_quest(character.id, %{id: @quest, state: 1, flags: 2, objectives: [1, 1, 0], reset: nil})

    player = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: 6,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    char = %{id: character.id, class: 1, race: 1, level: 6, total_xp: 5000, faction_id: 167}
    :ok = Instance.enter(zone, player, char, fake_connection())

    for n <- 1..2 do
      crystal = spawn_creature(zone, @crystal, 916, 219)
      Instance.activate_unit(zone, player.guid, crystal)
      assert {@quest, 2, ^n} = objective_update()
    end

    assert fragments(character.id) == 2
  end

  test "a collected fragment flies from the crystal to the player", %{
    character: character,
    zone: zone
  } do
    # Issue 1666: in retail a collected quest item flew to the character as a small icon with a
    # sound. The client draws that flight in its ServerLootGrant handler (WildStar64.exe
    # 0x1403db050 -> 0x1403dab40): when no unit has the grant's LootUnitId it flies a
    # Spell4ClientMissile from the owner unit to the looter, 3956 (Icon_Missle_Collectable) for a
    # CollectableUnit owner, else 3898 with the item's LootPinataInfo model. Nothing was sent.
    MemoryStore.save_quest(character.id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [1, 1, 0],
      reset: nil
    })

    player = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: 6,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    char = %{id: character.id, class: 1, race: 1, level: 6, total_xp: 5000, faction_id: 167}
    :ok = Instance.enter(zone, player, char, fake_connection())

    crystal = spawn_creature(zone, @crystal, 916, 219)
    Instance.activate_unit(zone, player.guid, crystal)
    assert {@quest, 2, 1} = objective_update()

    data = receive_packet(:server_loot_grant)
    {:ok, owner, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, looter, r} = PacketReader.read_bits(r, 32)
    {:ok, loot_unit_id, r} = PacketReader.read_bits(r, 32)
    {:ok, type, r} = PacketReader.read_bits(r, 32)
    {:ok, item_id, r} = PacketReader.read_bits(r, 32)
    {:ok, amount, _} = PacketReader.read_bits(r, 32)

    assert owner == crystal
    assert looter == player.guid
    # StaticItem, the fragment, one of it.
    assert {type, item_id, amount} == {0, @fragment, 1}
    # A LootUnitId no unit has: the client would otherwise destroy that unit.
    refute loot_unit_id in [0, crystal, player.guid]
  end
end
