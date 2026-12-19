defmodule BezgelorWorld.Tradeskills.OreWurmsTest do
  @moduledoc """
  Ore wurms and Wurm Tunnels (`BezgelorWorld.Zone.OreWurms`) through a real zone instance: a
  gathered iron node sends up the Iron Wurm instead of its ore, the wurm gives the ore and opens the
  tunnel for the miner who dug it up when it goes, and the tunnel takes that player to a fresh solo instance of
  the Algoroc tunnel world.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.{CreatureManager, Inventory, Tradeskills}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, OreWurms}

  @moduletag :database

  @position {3606.116, -844.536, -2145.469}
  @iron_node 18_563
  @iron_wurm 22_763
  @tunnel 35_379
  @iron_chunk 81_821
  # Expert's Laser Pickaxe: a tool for every node tier.
  @pickaxe 19_026
  # Algoroc (WorldZone 13) and its tunnel world.
  @algoroc 13
  @algoroc_tunnel 3_158

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    # Every mined node sends up a wurm (`OreWurms.roll/0`); test_helper.exs fixes the draw at none.
    OreWurms.put_roll(0.0)
    world_id = 971_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "OreWurmTest"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      OreWurms.put_roll(1.0)
    end)

    {:ok, zone: {world_id, 1}, world_id: world_id, pid: pid}
  end

  defp node(world_id, creature_id) do
    {:ok, guid} = CreatureManager.spawn_creature(1, @position, world_id)
    {x, y, z} = @position
    spawn_def = %{entity_type: 5, creature_id: creature_id, position: [x, y, z], display_info: 27_356}

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        %{c | entity: %{c.entity | creature_id: creature_id, name: "Node"}} |> Map.put(:spawn_def, spawn_def)
      end)

    guid
  end

  # The player's connection: every message it gets goes to the test (packets, and the teleport the
  # tunnel asks for).
  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, _data}} -> send(test, {:sent, opcode})
          other -> send(test, {:connection, other})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp miner(zone, name, world_zone_id) do
    c = player(name, level: 10).character

    entity = %Entity{
      guid: EntityId.player(c.id),
      type: :player,
      name: c.name,
      level: 10,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      c
      | race: 1,
        level: 10,
        total_xp: 0,
        faction_id: 167,
        active_path: 0,
        world_id: elem(zone, 0),
        world_zone_id: world_zone_id,
        title: 0
    }

    :ok = Instance.enter(zone, entity, character, connection())
    {:ok, _} = Tradeskills.learn(%{id: c.id, name: c.name}, 13, 0)
    equip_tool(c.id, @pickaxe)
    %{guid: entity.guid, cid: c.id}
  end

  # A press (F) needs a pickaxe in the Tool slot (EquippedItem 6).
  defp equip_tool(cid, item_id) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, 1, :admin)
    {:ok, _} = Inventory.commit(model)
    item = cid |> BezgelorDb.Inventory.get_items() |> Enum.find(&(&1.item_id == item_id))
    {:ok, _} = BezgelorDb.Inventory.move_item(item, :equipped, 0, 6)
  end

  defp sync(pid), do: Instance.loot_list(pid)

  defp near(ctx, creature_id) do
    ctx.zone
    |> Instance.creatures_in_range(@position, 5.0)
    |> Enum.find(&(&1.entity.creature_id == creature_id))
  end

  test "a gathered iron node sends up the Iron Wurm instead of its ore", ctx do
    a = miner(ctx.zone, "WurmMiner", @algoroc)
    node = node(ctx.world_id, @iron_node)

    Instance.activate_unit(ctx.zone, a.guid, node, :plain)
    sync(ctx.pid)

    assert Instance.get_creature(ctx.zone, node) == nil
    refute Enum.any?(Instance.loot_list(ctx.pid).drops, &(&1.drop.item_id == @iron_chunk))
    assert %{spawn_def: %{ore_wurm: %{tunnel_world: @algoroc_tunnel}}} = near(ctx, @iron_wurm)
  end

  test "the wurm comes up with the Iron Wurm's retail health and level, fighting the one who dug it up", ctx do
    a = miner(ctx.zone, "FightMiner", @algoroc)
    node = node(ctx.world_id, @iron_node)

    Instance.activate_unit(ctx.zone, a.guid, node, :plain)
    sync(ctx.pid)

    wurm = near(ctx, @iron_wurm)
    assert wurm.entity.max_health == 2_888
    assert wurm.entity.level == 10
    assert wurm.ai.state == :combat
    # A chunk for each quarter of its health lost in the fight.
    assert OreWurms.health_step(@iron_wurm) == 722
    assert OreWurms.health_step(@iron_node) == nil
    # It opens with Epicenter; the bigger wurms with Undermine.
    assert OreWurms.opener(@iron_wurm) == 70_417
    assert OreWurms.opener(34_008) == 40_572
    assert OreWurms.opener(@iron_node) == nil
  end

  test "a point of the wurm's Spew is cast by an invisible helper standing at a random point", ctx do
    a = miner(ctx.zone, "SpewMiner", @algoroc)
    node = node(ctx.world_id, @iron_node)
    Instance.activate_unit(ctx.zone, a.guid, node, :plain)
    sync(ctx.pid)
    wurm = near(ctx, @iron_wurm)

    {x, y, z} = @position
    point = {x + 3.0, y, z}
    send(ctx.pid, {:creature_delayed_cast, wurm.entity.guid, %{spell4_id: 40_578, ground_position: point, proxy_point: %{position: point, yaw: 0.0}}})
    sync(ctx.pid)

    # (its point is random, 3 to 20 m all round the wurm)
    helper =
      ctx.zone
      |> Instance.creatures_in_range(wurm.entity.position, 21.0)
      |> Enum.find(&match?(%{spawn_def: %{ore_wurm_helper: _}}, &1))

    assert %{spawn_def: %{ore_wurm_helper: wurm_guid, display_info: 21_780, plain: true}} = helper
    assert wurm_guid == wurm.entity.guid
    assert helper.entity.level == wurm.entity.level
    # An invisible spell caster (no nameplate) on the wurm's side.
    assert helper.entity.creature_id == 17_931
    assert helper.entity.faction == wurm.entity.faction
    refute Map.has_key?(helper.spawn_def, :ore_wurm)
    {hx, _, hz} = helper.entity.position
    {wx, _, wz} = wurm.entity.position
    distance = :math.sqrt((hx - wx) ** 2 + (hz - wz) ** 2)
    assert distance >= 2.99 and distance <= 12.01
  end

  test "a wurm under the ground shows no nameplate and bursts up with its own display where Undermine moved it", ctx do
    a = miner(ctx.zone, "BurrowMiner", @algoroc)
    node = node(ctx.world_id, @iron_node)
    Instance.activate_unit(ctx.zone, a.guid, node, :plain)
    sync(ctx.pid)
    %{entity: %{guid: guid, display_info: display}} = near(ctx, @iron_wurm)

    # (The Iron Wurm opens with Epicenter and comes up seen; it is put under the ground the way a
    # bigger wurm is spawned.)
    :ok =
      Instance.update_creature(ctx.zone, guid, fn c ->
        c |> Map.put(:burrowed_display, display) |> Map.put(:node_display, 21_780)
      end)

    burrowed = Instance.get_creature(ctx.zone, guid)
    assert OreWurms.burrowed?(burrowed)
    # Created as the invisible man, with the UI flag that hides the nameplate (0x20).
    packets = BezgelorProtocol.CreatureView.packets_for(burrowed)
    assert {:server_unit_flags, <<^guid::little-32, _flags::little-32, ui::little-32>>} =
             List.keyfind(packets, :server_unit_flags, 0)
    assert Bitwise.band(ui, 0x20) == 0x20
    assert BezgelorProtocol.CreatureView.node_display(burrowed) == 21_780

    # Undermine's ForcedMove put it at the player: it surfaces there with its own display.
    :sys.replace_state(ctx.pid, &OreWurms.surfaced(&1, guid))
    up = Instance.get_creature(ctx.zone, guid)
    refute OreWurms.burrowed?(up)
    assert BezgelorProtocol.CreatureView.node_display(up) == display
    # Its tunnel will open there, where it first came up.
    {x, y, z} = up.entity.position
    assert up.spawn_def.ore_wurm.came_up_at == [x, y, z]

    case List.keyfind(BezgelorProtocol.CreatureView.packets_for(up), :server_unit_flags, 0) do
      {:server_unit_flags, <<_::little-32, _::little-32, ui::little-32>>} -> assert Bitwise.band(ui, 0x20) == 0
      nil -> :ok
    end
  end

  test "with the chance at 0 the node gives its ore and no wurm comes", ctx do
    OreWurms.put_roll(1.0)
    a = miner(ctx.zone, "PlainMiner", @algoroc)
    node = node(ctx.world_id, @iron_node)

    Instance.activate_unit(ctx.zone, a.guid, node, :plain)
    sync(ctx.pid)

    assert Enum.any?(Instance.loot_list(ctx.pid).drops, &(&1.drop.item_id == @iron_chunk))
    assert near(ctx, @iron_wurm) == nil
  end

  test "the killed wurm gives its ore and opens the tunnel for its killer, which leads into the Algoroc tunnel",
       ctx do
    a = miner(ctx.zone, "TunnelMiner", @algoroc)
    node = node(ctx.world_id, @iron_node)
    Instance.activate_unit(ctx.zone, a.guid, node, :plain)
    sync(ctx.pid)
    %{entity: %{guid: wurm}} = near(ctx, @iron_wurm)

    # (Breaking the wurm and gathering it are the same `Harvest.gather`; the test gathers it.)
    Instance.activate_unit(ctx.zone, a.guid, wurm, :plain)
    sync(ctx.pid)

    assert Instance.get_creature(ctx.zone, wurm) == nil
    assert Enum.any?(Instance.loot_list(ctx.pid).drops, &(&1.drop.item_id == @iron_chunk))
    assert %{entity: %{guid: tunnel}, spawn_def: %{only_for: only_for}} = near(ctx, @tunnel)
    assert only_for == a.guid

    Instance.activate_unit(ctx.zone, a.guid, tunnel, :plain)
    sync(ctx.pid)

    assert_receive {:connection, {:teleport_to, %{world_id: @algoroc_tunnel, instance: %{fresh: true}} = to}}, 2_000
    assert to.zone_id == 2_120
    assert Instance.get_creature(ctx.zone, tunnel) == nil
  end

  test "the tunnel is for the miner who dug the wurm up, not for another miner who lands the last hit", ctx do
    a = miner(ctx.zone, "Digger", @algoroc)
    b = miner(ctx.zone, "LastHit", @algoroc)
    node = node(ctx.world_id, @iron_node)
    Instance.activate_unit(ctx.zone, a.guid, node, :plain)
    sync(ctx.pid)
    %{entity: %{guid: wurm}} = near(ctx, @iron_wurm)

    Instance.activate_unit(ctx.zone, b.guid, wurm, :plain)
    sync(ctx.pid)

    assert %{spawn_def: %{only_for: only_for}} = near(ctx, @tunnel)
    assert only_for == a.guid
  end

  test "another player cannot use someone else's tunnel", ctx do
    a = miner(ctx.zone, "Owner", @algoroc)
    b = miner(ctx.zone, "Stranger", @algoroc)
    node = node(ctx.world_id, @iron_node)
    Instance.activate_unit(ctx.zone, a.guid, node, :plain)
    sync(ctx.pid)
    %{entity: %{guid: wurm}} = near(ctx, @iron_wurm)
    Instance.activate_unit(ctx.zone, a.guid, wurm, :plain)
    sync(ctx.pid)
    %{entity: %{guid: tunnel}} = near(ctx, @tunnel)

    Instance.activate_unit(ctx.zone, b.guid, tunnel, :plain)
    sync(ctx.pid)

    refute_receive {:connection, {:teleport_to, _}}, 300
    assert Instance.get_creature(ctx.zone, tunnel) != nil
  end

  test "a wurm in a zone without tunnel data opens no tunnel", ctx do
    a = miner(ctx.zone, "Nowhere", 0)
    node = node(ctx.world_id, @iron_node)
    Instance.activate_unit(ctx.zone, a.guid, node, :plain)
    sync(ctx.pid)
    assert %{entity: %{guid: wurm}, spawn_def: %{ore_wurm: %{tunnel_world: nil}}} = near(ctx, @iron_wurm)

    Instance.activate_unit(ctx.zone, a.guid, wurm, :plain)
    sync(ctx.pid)

    assert near(ctx, @tunnel) == nil
    assert OreWurms.tunnel_for_zone(0) == nil
  end
end
