defmodule BezgelorWorld.Tradeskills.ActiveRelicNodesTest do
  @moduledoc """
  Active relic nodes (`BezgelorWorld.Zone.ActiveRelicNodes`) through a real zone instance: a
  gathered Standard Relic Node gives its Omni-Plasm and wakes up as the Active Standard Relic Node,
  which calls its warning; a Relic Security Probe goes for the gatherer and gives Omni-Plasm when
  killed, and opens the teleporter to the Omni-Plasm Laboratory (`BezgelorWorld.Zone.RelicLabs`),
  which takes the gatherer in; the active node gives more and does not wake up again, as does a
  laboratory's active node; its time runs out.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.{CreatureManager, Inventory, Tradeskills}
  alias BezgelorWorld.Zone.{ActiveRelicNodes, Instance, InstanceSupervisor}

  @moduletag :database

  @position {-2411.0, -900.0, -2859.0}
  # Creature2 "Standard Relic Node - Harvesting - Relic Hunter - Tier 1" (TradeskillHarvestingInfo 17).
  @standard_node 26_369
  @active_standard 26_456
  @probe 32_083
  @teleporter 69_320
  @standard_lab 3_262
  # Creature2 "Active Standard Relic Node" of the Standard laboratory (TradeskillHarvestingInfo 84).
  @lab_active_standard 68_975
  @standard_omniplasm 14_781
  @relic_hunter 18
  # Expert's Relic Blaster: a tool for every node tier.
  @relic_blaster 22_157

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})

    # Every gathered relic node wakes up, no active node sends out a probe (test_helper.exs puts both
    # draws back to "never").
    ActiveRelicNodes.put_roll(0.0)
    ActiveRelicNodes.put_probe_roll(100.0)
    world_id = 972_000 + System.unique_integer([:positive])

    {:ok, pid} =
      InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "ActiveRelicTest"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      ActiveRelicNodes.put_roll(100.0)
      ActiveRelicNodes.put_probe_roll(100.0)
    end)

    {:ok, zone: {world_id, 1}, world_id: world_id, pid: pid}
  end

  defp node(world_id, creature_id) do
    {:ok, guid} = CreatureManager.spawn_creature(1, @position, world_id)
    {x, y, z} = @position
    spawn_def = %{entity_type: 5, creature_id: creature_id, position: [x, y, z]}

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        %{c | entity: %{c.entity | creature_id: creature_id, name: "Node"}}
        |> Map.put(:spawn_def, spawn_def)
      end)

    guid
  end

  # The player's connection: the opcode of every packet it gets goes to the test.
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

  defp hunter(zone, name) do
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
        world_zone_id: 6,
        title: 0
    }

    :ok = Instance.enter(zone, entity, character, connection())
    {:ok, _} = Tradeskills.learn(%{id: c.id, name: c.name}, @relic_hunter, 0)
    equip_tool(c.id, @relic_blaster)
    entity.guid
  end

  # A press (F) needs a relic blaster in the Tool slot (EquippedItem 6).
  defp equip_tool(cid, item_id) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, 1, :admin)
    {:ok, _} = Inventory.commit(model)
    item = cid |> BezgelorDb.Inventory.get_items() |> Enum.find(&(&1.item_id == item_id))
    {:ok, _} = BezgelorDb.Inventory.move_item(item, :equipped, 0, 6)
  end

  defp sync(pid), do: Instance.loot_list(pid)

  defp near(ctx, creature_id) do
    ctx.zone
    |> Instance.creatures_in_range(@position, 8.0)
    |> Enum.find(&(&1.entity.creature_id == creature_id))
  end

  # The Omni-Plasm that dropped from units of `creature_id`, in all.
  defp omniplasm_from(pid, creature_id) do
    pid
    |> Instance.loot_list()
    |> Map.fetch!(:drops)
    |> Enum.filter(&(&1.creature_id == creature_id and &1.drop.item_id == @standard_omniplasm))
    |> Enum.map(& &1.drop.count)
    |> Enum.sum()
  end

  describe "creatures/1 (pure)" do
    test "each open-world relic tier has its active node and probe; the laboratories' nodes and the active ones have none" do
      at = fn info_id, tier ->
        %{tradeskill_id: @relic_hunter, harvesting_info_id: info_id, tier: tier}
      end

      assert ActiveRelicNodes.creatures(at.(17, 1)) == {26_456, 32_083}
      assert ActiveRelicNodes.creatures(at.(26, 2)) == {27_266, 32_085}
      assert ActiveRelicNodes.creatures(at.(27, 3)) == {27_268, 32_086}
      assert ActiveRelicNodes.creatures(at.(82, 4)) == {31_814, 32_087}
      assert ActiveRelicNodes.creatures(at.(83, 5)) == {31_817, 32_088}
      assert ActiveRelicNodes.creatures(at.(203, 5)) == {73_405, 73_406}

      # A laboratory node (89, "Tier 1 - Bonus"), an active node (84), a mining node.
      assert ActiveRelicNodes.creatures(at.(89, 1)) == nil
      assert ActiveRelicNodes.creatures(at.(84, 1)) == nil

      assert ActiveRelicNodes.creatures(%{tradeskill_id: 13, harvesting_info_id: 1, tier: 1}) ==
               nil
    end
  end

  test "a gathered relic node gives its Omni-Plasm and wakes up as the active node, which calls its warning",
       ctx do
    me = hunter(ctx.zone, "RelicWaker")
    node = node(ctx.world_id, @standard_node)

    Instance.activate_unit(ctx.zone, me, node, :plain)
    sync(ctx.pid)

    assert Instance.get_creature(ctx.zone, node) == nil
    assert omniplasm_from(ctx.pid, @standard_node) >= 2

    assert %{spawn_def: %{active_relic: %{gatherer: ^me}}, entity: active} =
             near(ctx, @active_standard)

    assert active.position == @position
    assert_receive {:sent, :server_story_text_unit}, 3_000
    assert near(ctx, @probe) == nil
  end

  test "a draw over the 7 % chance: the node just gives its Omni-Plasm", ctx do
    ActiveRelicNodes.put_roll(7.0)
    me = hunter(ctx.zone, "PlainHunter")
    node = node(ctx.world_id, @standard_node)

    Instance.activate_unit(ctx.zone, me, node, :plain)
    sync(ctx.pid)

    assert omniplasm_from(ctx.pid, @standard_node) >= 2
    assert near(ctx, @active_standard) == nil
  end

  test "the active node gives 3 to 5 Omni-Plasm and does not wake up again", ctx do
    me = hunter(ctx.zone, "ActiveHunter")
    node = node(ctx.world_id, @standard_node)
    Instance.activate_unit(ctx.zone, me, node, :plain)
    sync(ctx.pid)
    %{entity: %{guid: active}} = near(ctx, @active_standard)

    Instance.activate_unit(ctx.zone, me, active, :plain)
    sync(ctx.pid)

    assert Instance.get_creature(ctx.zone, active) == nil
    assert omniplasm_from(ctx.pid, @active_standard) in 3..5
    assert near(ctx, @active_standard) == nil
  end

  test "a probe goes for the gatherer and gives Omni-Plasm to its killer", ctx do
    ActiveRelicNodes.put_probe_roll(0.0)
    me = hunter(ctx.zone, "ProbeHunter")
    node = node(ctx.world_id, @standard_node)
    Instance.activate_unit(ctx.zone, me, node, :plain)
    sync(ctx.pid)

    assert %{entity: %{guid: probe}, spawn_def: %{relic_probe: %{gatherer: ^me}}} =
             near(ctx, @probe)

    assert %{ai: %{state: :combat, target_guid: ^me}} = Instance.get_creature(ctx.zone, probe)

    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, probe, me, 1_000_000)
    sync(ctx.pid)

    assert omniplasm_from(ctx.pid, @probe) in 1..2
  end

  test "a killed probe opens the laboratory teleporter on the active node's spot, for the gatherer alone", ctx do
    ActiveRelicNodes.put_probe_roll(0.0)
    me = hunter(ctx.zone, "LabFinder")
    node = node(ctx.world_id, @standard_node)
    Instance.activate_unit(ctx.zone, me, node, :plain)
    sync(ctx.pid)
    %{entity: %{guid: probe}} = near(ctx, @probe)
    assert near(ctx, @teleporter) == nil

    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, probe, me, 1_000_000)
    sync(ctx.pid)

    assert %{entity: teleporter, spawn_def: %{only_for: ^me, relic_lab: %{world_id: @standard_lab, owner: ^me}}} =
             near(ctx, @teleporter)

    assert teleporter.position == @position

    # Using it takes the player into a fresh solo instance of the Standard laboratory; it closes.
    Instance.activate_unit(ctx.zone, me, teleporter.guid, :plain)
    sync(ctx.pid)

    assert_receive {:connection, {:teleport_to, %{world_id: @standard_lab, zone_id: 4_701, instance: %{fresh: true}}}},
                   3_000

    assert Instance.get_creature(ctx.zone, teleporter.guid) == nil
  end

  test "another player cannot use the teleporter", ctx do
    ActiveRelicNodes.put_probe_roll(0.0)
    me = hunter(ctx.zone, "LabOwner")
    other = hunter(ctx.zone, "LabThief")
    node = node(ctx.world_id, @standard_node)
    Instance.activate_unit(ctx.zone, me, node, :plain)
    sync(ctx.pid)
    %{entity: %{guid: probe}} = near(ctx, @probe)
    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, probe, other, 1_000_000)
    sync(ctx.pid)

    # The gatherer is still in the zone: it opens for them, not for the killer.
    %{entity: %{guid: teleporter}, spawn_def: %{only_for: ^me}} = near(ctx, @teleporter)
    Instance.activate_unit(ctx.zone, other, teleporter, :plain)
    sync(ctx.pid)

    refute_received {:connection, {:teleport_to, _}}
    assert Instance.get_creature(ctx.zone, teleporter) != nil
  end

  test "a laboratory's active node gives an active node's 3 to 5 Omni-Plasm and does not wake up", ctx do
    me = hunter(ctx.zone, "LabHunter")
    node = node(ctx.world_id, @lab_active_standard)

    Instance.activate_unit(ctx.zone, me, node, :plain)
    sync(ctx.pid)

    assert omniplasm_from(ctx.pid, @lab_active_standard) in 3..5
    assert near(ctx, @active_standard) == nil
  end

  test "an active node nobody gathers goes when its time is up, with its F prompt", ctx do
    me = hunter(ctx.zone, "SlowHunter")
    node = node(ctx.world_id, @standard_node)
    Instance.activate_unit(ctx.zone, me, node, :plain)
    sync(ctx.pid)
    %{entity: %{guid: active}} = near(ctx, @active_standard)

    assert Enum.any?(
             Instance.creatures_in_range(ctx.zone, @position, 1.0),
             &(&1.spawn_def[:harvest_companion] == @active_standard)
           )

    send(ctx.pid, {:active_relic, {:expire, active, @active_standard}})
    sync(ctx.pid)

    assert Instance.get_creature(ctx.zone, active) == nil

    refute Enum.any?(
             Instance.creatures_in_range(ctx.zone, @position, 1.0),
             &(&1.spawn_def[:harvest_companion] == @active_standard)
           )
  end
end
