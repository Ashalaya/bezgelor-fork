defmodule BezgelorWorld.Zone.PathSettlerZoneTest do
  @moduledoc """
  Settler missions through a zone (`BezgelorWorld.Zone.PathHooks`), with the
  real inventory: resource nodes placed for the episode's hubs and gathered,
  a depot's build window, building an improvement (costs taken, status,
  hub mission credit), a refused build; and an Explorer scavenger hunt
  started at its creature. Every packet is checked by the client oracle.
  """
  use BezgelorWorld.ScriptCase

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorData.Paths
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Bank.Access
  alias BezgelorWorld.Handler.MailHandler
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Path.{MemoryStore, Settler}
  alias BezgelorWorld.Zone.Creatures

  @moduletag :database

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
    :ok
  end

  defmodule Spawner do
    @moduledoc false
    use BezgelorWorld.Script, name: "SettlerTestSpawner"

    @impl true
    def on_signal({:spawn, creature_id, position}, _data, _ctx),
      do: [{:spawn, creature_id, position, %{tag: :test}}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  # Northern Wilds: Settler episode 82 (hubs 46, 47, 48); resource place 17542.
  @resource_place {4041.0, -728.0, -5424.0}
  @salvaged_parts 14_400
  @resource_node 25_492
  @depot 18_717
  @hub_mission 650
  @display_point {4253.0, -742.0, -5661.0}

  defp start(path) do
    {_account, character} = account_with_character(%{world_id: 426, world_zone_id: 35})
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    world_id = 962_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: world_id, scripts: [{:map, [world_id], Spawner, nil}])
    conn = connection()

    guid =
      enter(zone, conn,
        id: character.id,
        position: @resource_place,
        character: [active_path: path, world_zone_id: 35, name: character.name]
      )

    _ = collect_packets(500)
    {zone, guid, character}
  end

  defp spawn_at(zone, creature_id, position) do
    [%{id: spawner}] = for s <- script_list(zone), s.name == "SettlerTestSpawner", do: s

    Instance.scripts(
      zone,
      {:trigger, spawner, :on_signal, [{:spawn, creature_id, position}, nil]}
    )

    [c | _] = eventually(fn -> creatures_of(zone, creature_id, position, 5.0) end, 3_000)
    c.entity.guid
  end

  defp mission_update(mission) do
    data = await_packet(:server_path_mission_update, 60_000)
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, _} = PacketReader.read_bits(r, 32)

    if id == mission,
      do: %{completed: completed == 1, flags: flags},
      else: mission_update(mission)
  end

  defp build_result do
    data = await_packet(:server_path_settler_build_result, 60_000)
    r = PacketReader.new(data)
    {:ok, result, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = PacketReader.read_bits(r, 15)
    {:ok, group, _} = PacketReader.read_bits(r, 14)
    {result, group}
  end

  # Every packet up to and with the build result: the first build of a run reads the client's whole creature
  # table, which can take longer than the second of quiet `collect_packets/1` waits for.
  defp packets_to_build_result do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        if op == :server_path_settler_build_result, do: [{op, data}], else: [{op, data} | packets_to_build_result()]
    after
      60_000 -> flunk("no build result")
    end
  end

  test "resource nodes are placed and gathered; a depot builds an improvement for the hub mission" do
    {zone, guid, character} = start(1)

    # The hub's resource places got nodes; activating one gives a part.
    [node | _] =
      eventually(fn -> creatures_of(zone, @resource_node, @resource_place, 10.0) end, 3_000)

    Instance.activate_unit(zone, guid, node.entity.guid)

    assert eventually(
             fn -> Inventory.item_count(Inventory.load(character.id), @salvaged_parts) == 1 end,
             10_000
           )

    assert eventually(
             fn ->
               creatures_of(zone, @resource_node, @resource_place, 1.0)
               |> Enum.all?(&(&1.entity.guid != node.entity.guid))
             end,
             3_000
           )

    # Enough parts for the Medical Station (5) and one more build.
    {:ok, model} =
      Inventory.create(Inventory.load(character.id), @salvaged_parts, 9, :path_reward)

    {:ok, _} = Inventory.commit(model)

    depot = spawn_at(zone, @depot, @resource_place)
    Instance.activate_unit(zone, guid, depot)
    _ = await_packet(:server_path_settler_build_invoke, 60_000)

    Instance.path_mission(zone, guid, {:build_tier, 11, 0})
    assert build_result() == {0, 11}
    _ = await_packet(:server_path_settler_build_status, 60_000)
    assert %{completed: false, flags: 1} = mission_update(@hub_mission)
    assert Inventory.item_count(Inventory.load(character.id), @salvaged_parts) == 5

    # The Medical Station stands while the improvement does: the test's depot stands far from
    # Settler's Reach, so at the groups' display point (WorldLocation2 17552, the real depot's place).
    assert [_] = eventually(fn -> creatures_of(zone, 16_579, @display_point, 10.0) end, 3_000)

    # A second group, then not enough parts for a third build.
    Instance.path_mission(zone, guid, {:build_tier, 12, 0})
    assert build_result() == {0, 12}
    assert %{flags: 2} = mission_update(@hub_mission)
    # Its display spell 31503 activates the Basic Shield Charging Booster (25873).
    assert [_] = eventually(fn -> creatures_of(zone, 25_873, @display_point, 10.0) end, 3_000)
    Instance.path_mission(zone, guid, {:build_tier, 13, 0})
    assert build_result() == {1, 13}
    assert Inventory.item_count(Inventory.load(character.id), @salvaged_parts) == 0

    assert %{improvements: improvements} = Instance.path_summary(zone)
    assert Enum.map(improvements, & &1.group_id) |> Enum.sort() == [11, 12]
  end

  # Reports 3305, 3307: the player built at Elderoot Refuge's depot (28512) and was "stuck in the attribute selection".
  # That depot builds the Attribute Boost Selector (736) and the Aurin War Council (1453). The selector's display spell
  # 31308 "Settler Template Improvement Activate - Attribute Action Bar" puts a bar of attributes in place of the
  # player's, with no time limit; it was cast on everyone near the depot at the build and every 30 s after it.
  test "a selector's bar comes up for the player who uses its station, not for everyone near the depot" do
    {zone, guid, character} = start(1)

    {:ok, model} = Inventory.create(Inventory.load(character.id), @salvaged_parts, 30, :path_reward)
    {:ok, _} = Inventory.commit(model)

    depot = spawn_at(zone, 28_512, @resource_place)
    Instance.activate_unit(zone, guid, depot)
    _ = await_packet(:server_path_settler_build_invoke, 60_000)

    # The selector, then the War Council twice.
    for group <- [736, 1453, 1453] do
      Instance.path_mission(zone, guid, {:build_tier, group, 0})
      packets = packets_to_build_result() ++ collect_packets(1_000)
      refute List.keymember?(packets, :server_show_action_bar, 0), "the build of #{group} put up a bar"
    end

    assert %{improvements: improvements} = Instance.path_summary(zone)
    assert improvements |> Enum.map(& &1.group_id) |> Enum.sort() == [736, 1453]

    # Its station (25697) still does.
    station = spawn_at(zone, 25_697, @resource_place)
    Instance.activate_unit(zone, guid, station)
    _ = await_packet(:server_show_action_bar, 10_000)
  end

  # Build the first tier of `group_id` at its own depot, the resources given. The depot and the place the
  # improvement's structure goes to (the group's display point).
  defp build(zone, guid, character, group_id) do
    group = Paths.row(:improvement_group, group_id)
    hub = Paths.row(:settler_hub, group.pathSettlerHubId)

    for {item, count} <- Settler.costs(hub, Settler.tier(group, 0)) do
      {:ok, model} = Inventory.create(Inventory.load(character.id), item, count, :path_reward)
      {:ok, _} = Inventory.commit(model)
    end

    depot = spawn_at(zone, group.creature2IdDepot, @resource_place)
    Instance.activate_unit(zone, guid, depot)
    _ = await_packet(:server_path_settler_build_invoke, 60_000)
    Instance.path_mission(zone, guid, {:build_tier, group_id, 0})
    assert build_result() == {0, group_id}

    {:ok, at} = BezgelorData.Store.get_world_location(group.worldLocation2IdDisplayPoint)
    {depot, {at.position0, at.position1, at.position2}}
  end

  defp end_improvement({world_id, instance_id}, group_id) do
    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      put_in(
        state.path_hooks.settler.improvements[group_id].expires_at,
        System.monotonic_time(:millisecond) - 1
      )
    end)
  end

  defp session_at({world_id, instance_id}, position),
    do: %{world_id: world_id, instance_id: instance_id, entity: %{position: position}}

  # 2618: Northern Wilds, Exile. 1136: Dominion, hub 12.
  for group_id <- [2618, 1136] do
    test "a built bank box (group #{group_id}) opens the bank within reach, and goes when the improvement ends" do
      {zone, guid, character} = start(1)
      {depot, place} = build(zone, guid, character, unquote(group_id))

      assert [box] = eventually(fn -> creatures_of(zone, 18_838, place, 10.0) end, 3_000)
      # It only stands there: no tick looks at it while nobody is near.
      refute Creatures.autonomous?(box)
      {x, y, z} = box.entity.position

      assert {:ok, opened} = Access.open(session_at(zone, {x + 2.0, y, z}), box.entity.guid)
      assert Access.open?(opened)
      assert {:error, :too_far} = Access.open(session_at(zone, {x + 60.0, y, z}), box.entity.guid)
      assert {:error, :not_a_banker} = Access.open(session_at(zone, @resource_place), depot)

      end_improvement(zone, unquote(group_id))
      assert eventually(fn -> creatures_of(zone, 18_838, place, 10.0) == [] end, 10_000)
      refute Access.open?(opened)
    end
  end

  # 33: Exile, hub 13. 683: Dominion, hub 11.
  for group_id <- [33, 683] do
    test "a built mailbox (group #{group_id}) is one within reach, and goes when the improvement ends" do
      {zone, guid, character} = start(1)
      {depot, place} = build(zone, guid, character, unquote(group_id))

      assert [box] = eventually(fn -> creatures_of(zone, 18_829, place, 10.0) end, 3_000)
      # It only stands there: no tick looks at it while nobody is near.
      refute Creatures.autonomous?(box)
      {x, y, z} = box.entity.position
      near = session_at(zone, {x + 2.0, y, z})
      far = session_at(zone, {x + 60.0, y, z})

      assert MailHandler.mailbox_in_range?(near, box.entity.guid)
      assert MailHandler.any_mailbox_in_range?(near)
      refute MailHandler.mailbox_in_range?(far, box.entity.guid)
      refute MailHandler.any_mailbox_in_range?(far)
      refute MailHandler.mailbox_in_range?(session_at(zone, @resource_place), depot)

      end_improvement(zone, unquote(group_id))
      assert eventually(fn -> creatures_of(zone, 18_829, place, 10.0) == [] end, 10_000)
      refute MailHandler.mailbox_in_range?(near, box.entity.guid)
    end
  end

  # ServerPathSettlerBuildStatusList: hub (14 bits), count (32), then per group: id (14), tier
  # (32), time left (32), bundles (32). `%{group_id => tier}`.
  defp status_list do
    r = PacketReader.new(await_packet(:server_path_settler_build_status_list, 60_000))
    {:ok, hub, r} = PacketReader.read_bits(r, 14)
    {:ok, count, r} = PacketReader.read_bits(r, 32)

    {tiers, _} =
      Enum.map_reduce(1..count//1, r, fn _, r ->
        {:ok, group, r} = PacketReader.read_bits(r, 14)
        {:ok, tier, r} = PacketReader.read_bits(r, 32)
        {:ok, _left, r} = PacketReader.read_bits(r, 32)
        {:ok, _bundles, r} = PacketReader.read_bits(r, 32)
        {{group, tier}, r}
      end)

    {hub, Map.new(tiers)}
  end

  # Report 1570: at the Coldburrow depot (18738, hub 48, groups 14-17, one tier each) the build
  # window listed all four with a blank button. The client never sets an improvement group's
  # tier itself (its object, built at load by 0x140492ef0, leaves +0x6c as the allocator gave
  # it); only the status messages do (0x140618400, 0x1406187e0). Its "none" is -1
  # (SettlerImprovement:GetImprovements, 0x140681e58 and 0x140682053): a tier equal to the
  # group's is bIsActive, and BuildMap shows an active tier's time left ("" at 0) as its button.
  test "opening a depot tells the client which of its groups are not built (tier -1)" do
    {zone, guid, _character} = start(1)

    depot = spawn_at(zone, 18_738, @resource_place)
    Instance.activate_unit(zone, guid, depot)

    assert {48, tiers} = status_list()
    assert tiers == %{14 => 0xFFFF_FFFF, 15 => 0xFFFF_FFFF, 16 => 0xFFFF_FFFF, 17 => 0xFFFF_FFFF}
    _ = await_packet(:server_path_settler_build_invoke, 60_000)
  end

  test "a build away from any opened depot is refused" do
    {zone, guid, _character} = start(1)
    Instance.path_mission(zone, guid, {:build_tier, 11, 0})
    assert build_result() == {1, 11}
  end

  test "an Explorer's scavenger hunt starts at its creature and lists its clues" do
    {_account, character} = account_with_character(%{world_id: 51, world_zone_id: 13})
    MemoryStore.reset(character.id)
    world_id = 963_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: world_id, scripts: [{:map, [world_id], Spawner, nil}])
    conn = connection()

    guid =
      enter(zone, conn,
        id: character.id,
        position: {0.0, 0.0, 0.0},
        character: [active_path: 3, world_zone_id: 13, level: 10]
      )

    _ = collect_packets(500)

    hunt = BezgelorData.Paths.row(:scavenger_hunt, BezgelorData.Paths.mission(700).objectId)
    start = spawn_at(zone, hunt.creature2IdStart, {2.0, 0.0, 0.0})
    Instance.activate_unit(zone, guid, start)

    packets = collect_packets(5_000)

    clue_messages =
      Enum.filter(packets, fn {op, _} ->
        op in [
          :server_path_explorer_scavenger_hunt_clue_add_unit_list,
          :server_path_explorer_scavenger_hunt_clue_add_world_location
        ]
      end)

    assert length(clue_messages) == 3
  end
end
