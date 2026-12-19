defmodule BezgelorWorld.PublicEvent.VirtualItemDepositZoneTest do
  @moduledoc """
  A virtual item objective in a real zone instance (GitHub #244): a unit of the objective yields the
  item as a loot pinata and the client is sent it, looting it fills the player's hold, and the depot
  takes that hold from either use of it — `ClientActivateUnit` and `ClientEntityInteraction`
  (`Zone.Loot`, `Zone.Instance.virtual_item_drops/3`, `virtual_item_deposited/3`).

  The row is the Star-Comm Depot's (event 572, objective 2544): the Corrupted Vault Scout (58394)
  carries virtual item 1031 and the Star-Comm Depot (58396) takes it. The event has no definition on
  this base (`BezgelorWorld.PublicEvent.Definitions.get/1` gives `%{id: 572}`), so the test writes
  one, and spawns the two units: no spawn document places them yet (the virtual item unit test lists
  them as pending instance data).

  Presentation: a VirtualItem row is a name, an icon and a quality, and the client data has no sound,
  animation or effect of its own for a pickup or a deposit — nothing to send beyond the loot
  presentation the client animates. That is what this file checks: the pinata unit's drop registered
  on the corpse (`ServerLootNotify`, LootItemType VirtualItem) and, on the loot, the grant
  (`ServerLootGrant`) that makes the client destroy the pinata and fire `LootTakenBy`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.LootItem
  alias BezgelorWorld.Zone.Instance

  @event 572
  @objective 2544
  @source 58_394
  @depot 58_396
  @item 1031

  defmodule Spawner do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:spawn, {creature_id, {x, y, z}, count}, _ctx),
      do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, tag: :spawned, count: count}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  defp definition do
    BezgelorWorld.PublicEvent.Definitions.parse(%{
      "events" => [
        %{
          "id" => @event,
          "start" => %{"kind" => "script"},
          "anchor" => [0.0, 0.0, 0.0],
          "radius" => 120
        }
      ]
    })
    |> Map.fetch!(@event)
  end

  setup do
    zone = start_zone(scripts: [{:map, :all, Spawner, nil}], public_events: [definition()])
    player = enter(zone, connection(), position: {0.0, 0.0, 0.0}, health: 100_000_000)
    assert :ok = activity(zone, {:start, @event, :gm})
    await_packet(:server_public_event_start, 3_000)
    assert :ok = activity(zone, {:activate, @event, @objective})
    collect_packets(300)

    [source] = spawn_unit(zone, @source, {4.0, 0.0, 0.0})
    [depot] = spawn_unit(zone, @depot, {6.0, 0.0, 0.0})
    {:ok, zone: zone, player: player, source: source, depot: depot}
  end

  defp spawn_unit(zone, creature_id, position) do
    before = creatures_of(zone, creature_id, position, 60.0) |> Enum.map(& &1.entity.guid)
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {creature_id, position, 1}])

    creatures_of(zone, creature_id, position, 60.0)
    |> Enum.map(& &1.entity.guid)
    |> Kernel.--(before)
    |> Enum.map(&%{entity: %{guid: &1}})
  end

  defp count(zone, objective) do
    case activity(zone, :public_events) do
      %{running: [e | _]} -> Map.get(e.objectives, objective)
      _ -> nil
    end
  end

  # One pickup: kill the objective's unit, read the pinata's drop off the notify, and loot it.
  defp pickup(zone, player, source) do
    damage(zone, source.entity.guid, player, 100_000_000)
    notify = await_packet(:server_loot_notify, 5_000)
    items = notify_items(notify)

    assert Enum.any?(
             items,
             &(&1.item_id == @item and &1.type == LootItem.type_id(:virtual_item))
           ),
           "the notify carries no VirtualItem #{@item}: #{inspect(items)}"

    drop = Enum.find(items, &(&1.item_id == @item))
    Instance.loot(zone, player, {:loot_item, drop.loot_unit_id})
    drop
  end

  test "a pickup from the objective's unit: the pinata and its grant reach the client", %{
    zone: zone,
    player: player,
    source: source
  } do
    assert count(zone, @objective) == 0

    drop = pickup(zone, player, source)
    assert drop.loot_unit_id > 0

    # The grant is the client's cue that the pinata is taken (it destroys the unit and fires
    # LootTakenBy); the client's own loot animation is the only presentation a virtual item has.
    assert_receive {:sent, :server_loot_grant, _payload, :ok}, 5_000
    assert script_errors(zone) == []
  end

  test "interacting with the depot deposits what the player holds (ClientEntityInteraction)", %{
    zone: zone,
    player: player,
    source: source,
    depot: depot
  } do
    pickup(zone, player, source)
    # A pickup fills the hold; it does not count until the depot takes it.
    assert count(zone, @objective) == 0
    collect_packets(300)

    Instance.entity_interact(zone, player, depot.entity.guid)

    assert eventually(fn -> count(zone, @objective) == 1 end, 5_000),
           "the deposit did not count: #{inspect(count(zone, @objective))}"

    # The deposit's presentation: the objective's status update carries the depot's items and how many
    # were given (client data type 3, VirtualItemDepot), which the tracker draws.
    status = await_status(@objective)
    assert status.data_type == 3
    assert status.items == [{@item, 1}]
    assert status.count == 1
    assert script_errors(zone) == []
  end

  test "activating the depot deposits too (ClientActivateUnit)", %{
    zone: zone,
    player: player,
    source: source,
    depot: depot
  } do
    pickup(zone, player, source)
    Instance.activate_unit(zone, player, depot.entity.guid)

    assert eventually(fn -> count(zone, @objective) == 1 end, 5_000),
           "the deposit did not count: #{inspect(count(zone, @objective))}"

    assert script_errors(zone) == []
  end

  # The objective's status the client was sent (ServerPublicEventObjectiveUpdate: ObjectiveId 15, then
  # the status: Status 32, Count 32, DynamicMax 32, Ratio f32, State 32, DataType 3, and for DataType 3
  # the depot's items as Count 32, ItemId 14 / Count 32 each).
  defp await_status(objective) do
    payload = await_packet(:server_public_event_objective_update, 5_000)
    {:ok, id, r} = PacketReader.read_bits(PacketReader.new(payload), 15)
    {:ok, status, r} = PacketReader.read_bits(r, 32)
    {:ok, count, r} = PacketReader.read_bits(r, 32)
    {:ok, max, r} = PacketReader.read_bits(r, 32)
    {:ok, _ratio, r} = PacketReader.read_bits(r, 32)
    {:ok, _state, r} = PacketReader.read_bits(r, 32)
    {:ok, data_type, r} = PacketReader.read_bits(r, 3)
    {:ok, item_count, r} = PacketReader.read_bits(r, 32)

    {items, _r} =
      Enum.reduce(1..max(item_count, 0)//1, {[], r}, fn _, {items, r} ->
        {:ok, item, r} = PacketReader.read_bits(r, 14)
        {:ok, n, r} = PacketReader.read_bits(r, 32)
        {[{item, n} | items], r}
      end)

    assert id == objective, "the status is for objective #{id}, not #{objective}"

    %{
      status: status,
      count: count,
      dynamic_max: max,
      data_type: data_type,
      items: Enum.reverse(items)
    }
  end

  # ServerLootNotify: OwnerUnitId 32, ParentUnitId 32, Explosion 1, LootItemsCount 32, then the
  # LootItems (LootUnitId 32, Type 32, ItemId 32, Amount 32, four flags, RollTime 32,
  # RandomCircuitData 64, RandomGlyphData 32, ItemQuality2Id 32, MasterListCount 32).
  defp notify_items(payload) do
    {:ok, _owner, r} = PacketReader.read_bits(PacketReader.new(payload), 32)
    {:ok, _parent, r} = PacketReader.read_bits(r, 32)
    {:ok, _explosion, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_bits(r, 32)

    {items, _r} =
      Enum.reduce(1..max(count, 0)//1, {[], r}, fn _, {items, r} ->
        {:ok, loot_unit_id, r} = PacketReader.read_bits(r, 32)
        {:ok, type, r} = PacketReader.read_bits(r, 32)
        {:ok, item_id, r} = PacketReader.read_bits(r, 32)
        {:ok, amount, r} = PacketReader.read_bits(r, 32)
        {:ok, _flags, r} = PacketReader.read_bits(r, 4)
        {:ok, _roll_time, r} = PacketReader.read_bits(r, 32)
        {:ok, _circuit, r} = PacketReader.read_bits(r, 64)
        {:ok, _glyph, r} = PacketReader.read_bits(r, 32)
        {:ok, _quality, r} = PacketReader.read_bits(r, 32)
        {:ok, masters, r} = PacketReader.read_bits(r, 32)

        r =
          Enum.reduce(1..max(masters, 0)//1, r, fn _, r ->
            {:ok, _realm, r} = PacketReader.read_bits(r, 14)
            {:ok, _id, r} = PacketReader.read_bits(r, 64)
            r
          end)

        {[%{loot_unit_id: loot_unit_id, type: type, item_id: item_id, amount: amount} | items], r}
      end)

    Enum.reverse(items)
  end
end
