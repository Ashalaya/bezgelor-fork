defmodule BezgelorWorld.Zone.WornLooksCacheTest do
  @moduledoc """
  A zone entry describes every other player to the newcomer. Their worn items and costumes are read
  once, not at every entry; and every change of either shows in the next create packet.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Costumes, Inventory}
  alias BezgelorProtocol.{Appearance, EquippedSlot}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @pos {1000.0, 10.0, 1000.0}
  # A visible level 5 weapon (EquippedItem 16) and a plain visible chest piece.
  @weapon 50_873
  @weapon_slot 16

  setup do
    world_id = 970_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, zone_pid: pid}
  end

  test "an entry reads no more for a fuller zone", %{zone: zone, zone_pid: pid} do
    for n <- 1..2, do: enter(zone, player(rem(n, 2) == 0))
    few = entry_queries(zone, pid, player(false))
    for n <- 1..3, do: enter(zone, player(rem(n, 2) == 0))
    many = entry_queries(zone, pid, player(false))

    IO.puts("entry queries with 2 others: #{inspect(few, width: :infinity)}\nentry queries with 6 others: #{inspect(many, width: :infinity)}")

    for table <- ["inventory_items", "characters", "character_costumes", "character_costume_items"] do
      assert Map.get(many, table, 0) == Map.get(few, table, 0), table
    end
  end

  test "the visuals are the ones read from the database, through every change" do
    character = player(false)
    assert_visuals(character)

    # equipment (apply_changes), then a costume over it: saved, worn, changed, taken off, deleted
    [item] = Inventory.get_items(character.id, :equipped)
    {:ok, _} = Inventory.apply_changes([{:place, item, :bag, 3}])
    assert_visuals(character)
    item = Inventory.get_item(character.id, item.id)
    {:ok, _} = Inventory.apply_changes([{:place, item, :equipped, @weapon_slot}])
    item = Inventory.get_item(character.id, item.id)
    assert_visuals(character)

    {:ok, _} = Costumes.save(character.id, 0, 0x7F, %{6 => %{item2_id: @weapon, dye_data: 5}})
    :ok = Costumes.set_active(character.id, 0)
    assert_visuals(character)

    {:ok, _} = Costumes.save(character.id, 0, 0, %{})
    assert_visuals(character)

    {:ok, _} = Costumes.save(character.id, 0, 0x7F, %{6 => %{item2_id: @weapon, dye_data: 9}})
    assert_visuals(character)

    :ok = Costumes.set_active(character.id, -1)
    assert_visuals(character)

    :ok = Costumes.set_active(character.id, 0)
    assert_visuals(character)
    1 = Costumes.delete(character.id, 0)
    assert_visuals(character)

    {:ok, _} = Costumes.save(character.id, 1, 0x7F, %{6 => %{item2_id: @weapon, dye_data: 5}})
    :ok = Costumes.set_active(character.id, 1)
    assert_visuals(character)
    1 = Costumes.delete_all(character.id)
    assert_visuals(character)

    # take it off again
    {:ok, _} = Inventory.apply_changes([{:place, item, :bag, 3}])
    assert_visuals(character)
  end

  # The packet's visuals against the same worked out straight from the database.
  defp assert_visuals(character) do
    for default_gear <- [true, false] do
      gear =
        character.id
        |> Inventory.get_items(:equipped)
        |> EquippedSlot.visuals()
        |> Enum.map(fn {slot, display} -> {slot, display, 0, 0} end)

      gear =
        if gear == [] and default_gear,
          do: Enum.map(BezgelorData.Store.get_class_gear_visuals(character.class), &{&1.slot, &1.display_id, 0, 0}),
          else: gear

      expected = Appearance.apply_costume(gear, Costumes.active(character.id))

      assert Enum.take(ServerEntityCreate.player_visuals(character, default_gear: default_gear), -length(expected)) ==
               expected
    end
  end

  defp equipped_row(character, item_id),
    do: %{character_id: character.id, item_id: item_id, container_type: :equipped, bag_index: 0, slot: @weapon_slot, quantity: 1, max_stack: 1}

  defp player(costume?) do
    account = create_account("looks")
    character = create_character!(account.id)
    {:ok, _} = Inventory.apply_changes([{:insert, equipped_row(character, @weapon)}])

    if costume? do
      {:ok, _} = Costumes.save(character.id, 0, 0x7F, %{6 => %{item2_id: @weapon, dye_data: 3}})
      :ok = Costumes.set_active(character.id, 0)
    end

    BezgelorDb.Characters.get_character(character.id)
  end

  defp enter(zone, character) do
    connection =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            _ -> loop.(loop)
          end
        end

        loop.(loop)
      end)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 1,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    :ok = Instance.enter(zone, entity, character, connection)
    guid
  end

  # The queries the zone process runs while `character` enters, by table.
  defp entry_queries(zone, zone_pid, character) do
    test = self()
    handler = "queries-#{inspect(make_ref())}"

    :telemetry.attach(
      handler,
      [:bezgelor_db, :repo, :query],
      fn _event, _measurements, meta, _ -> if self() == zone_pid, do: send(test, {handler, meta.source}) end,
      nil
    )

    try do
      enter(zone, character)
    after
      :telemetry.detach(handler)
    end

    drain(handler, %{})
  end

  defp drain(handler, counts) do
    receive do
      {^handler, source} -> drain(handler, Map.update(counts, source, 1, &(&1 + 1)))
    after
      0 -> counts
    end
  end
end
