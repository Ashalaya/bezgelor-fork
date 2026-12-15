defmodule BezgelorWorld.Zone.NodeStageTest do
  @moduledoc """
  A dug-in mining node hit by a player (`Zone.Creatures.damage/5`): its stone steps down to the
  next smaller display at a third, two thirds and 80 % of its health lost, and the hit that breaks
  it tells the client no 0 health and no death (the model has no dug-in death: the client stood the
  crab up and let it fall over). An ordinary creature still shows its death.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.Creatures

  # Algoroc; an Iron Node of NexusForever's captured object spawns (display 27356, 2310 health).
  @algoroc 22
  @iron_node 18_563
  @attacker 0x0100_0001

  setup do
    on_exit(fn -> CreatureViewers.remove_all(self()) end)
    :ok
  end

  defp now, do: System.monotonic_time(:millisecond)

  # An Iron Node of the biggest size (4 steps of 770: its whole stone), or of `health`.
  defp loaded_node(health \\ 3_080) do
    {:ok, zone} = Store.get_creature_spawns(@algoroc)
    spawn_def = Enum.find(zone.object_spawns, &(&1.creature_id == @iron_node))
    {_count, cs} = Creatures.load_spawns(Creatures.new(@algoroc), spawns: [spawn_def])

    {guid, node} =
      Enum.find(cs.creatures, fn {_guid, c} -> c.entity.creature_id == @iron_node end)

    node = %{node | entity: %{node.entity | health: health, max_health: health}}
    cs = %{cs | creatures: Map.put(cs.creatures, guid, node)}
    CreatureViewers.add(guid, self())
    {guid, health, cs}
  end

  # The display a late viewer's ServerEntityCreate carries (its spawn's own when nil: 27356).
  defp created_display(cs, guid), do: CreatureView.node_display(Map.fetch!(cs.creatures, guid)) || 27_356

  # Every packet sent to this viewer so far, as {opcode, payload}.
  defp sent do
    receive do
      {:"$gen_cast", {:send_packet, opcode, payload}} -> [{opcode, payload} | sent()]
    after
      0 -> []
    end
  end

  # The display of each ServerEntityVisualUpdate sent (UnitId u32, Race 5, Sex 2, CreatureId 18, DisplayInfo 17).
  defp displays(packets) do
    for {:server_entity_visual_update, payload} <- packets do
      reader = PacketReader.new(payload)
      {:ok, _unit, reader} = PacketReader.read_uint32(reader)
      {:ok, _race, reader} = PacketReader.read_bits(reader, 5)
      {:ok, _sex, reader} = PacketReader.read_bits(reader, 2)
      {:ok, _creature, reader} = PacketReader.read_bits(reader, 18)
      {:ok, display, _reader} = PacketReader.read_bits(reader, 17)
      display
    end
  end

  defp hit(cs, guid, amount) do
    {_result, cs} = Creatures.damage(cs, guid, @attacker, amount, now())
    cs
  end

  test "the stone steps down at a third, two thirds and 80 % of its health lost" do
    {guid, max, cs} = loaded_node()

    cs = hit(cs, guid, div(max, 3) - 10)
    assert displays(sent()) == []

    cs = hit(cs, guid, 20)
    assert displays(sent()) == [27_357]

    cs = hit(cs, guid, div(max, 3))
    assert displays(sent()) == [27_358]

    cs = hit(cs, guid, div(max * 8, 10) - (div(max, 3) - 10 + 20 + div(max, 3)) + 1)
    packets = sent()
    assert displays(packets) == [27_359]
    # The new model is held dug in again (Emotes 80).
    assert Enum.any?(packets, &match?({:server_entity_stand_state, _}, &1))

    # A player who comes later sees the smaller stone too.
    create = CreatureView.packets_for(Map.fetch!(cs.creatures, guid)) |> hd()
    assert {:server_entity_create, _} = create
    assert Map.fetch!(cs.creatures, guid).node_display == 27_359
  end

  describe "smaller nodes start with a smaller stone (BurrowedNodes.start_stage/2)" do
    test "the biggest (3,080) shows its whole stone" do
      {guid, _max, cs} = loaded_node(3_080)
      assert created_display(cs, guid) == 27_356
    end

    test "a middle one (2,310) starts one stage smaller and steps down at two thirds and 80 %" do
      {guid, max, cs} = loaded_node(2_310)
      assert created_display(cs, guid) == 27_357

      cs = hit(cs, guid, div(max, 3) + 10)
      assert displays(sent()) == []

      cs = hit(cs, guid, div(max, 3))
      assert displays(sent()) == [27_358]

      _cs = hit(cs, guid, div(max, 5))
      assert displays(sent()) == [27_359]
    end

    test "a small one (1,540) starts two stages smaller, the last at 80 %" do
      {guid, max, cs} = loaded_node(1_540)
      assert created_display(cs, guid) == 27_358
      assert BezgelorData.BurrowedNodes.next_display(@iron_node, max) == 27_359

      cs = hit(cs, guid, div(max * 7, 10))
      assert displays(sent()) == []

      _cs = hit(cs, guid, div(max, 10) + 1)
      assert displays(sent()) == [27_359]
    end
  end

  test "the breaking hit sends no 0 health and no death state" do
    {guid, max, cs} = loaded_node()

    {result, _cs} = Creatures.damage(cs, guid, @attacker, max, now())
    assert {:ok, :killed, _} = result

    opcodes = Enum.map(sent(), &elem(&1, 0))
    refute :server_entity_death_state in opcodes
    refute :server_entity_health_update in opcodes
  end

  describe "a node that digs itself out and runs (scurry)" do
    setup do
      previous = Application.get_env(:bezgelor_world, :ore_node_scurry_chance)
      Application.put_env(:bezgelor_world, :ore_node_scurry_chance, 100)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_world, :ore_node_scurry_chance, previous),
          else: Application.delete_env(:bezgelor_world, :ore_node_scurry_chance)
      end)
    end

    # The {stand_state, emote} of each ServerEntityStandState sent (UnitId u32, StandState 4, EmoteId 14).
    defp stand_states(packets) do
      for {:server_entity_stand_state, payload} <- packets do
        reader = PacketReader.new(payload)
        {:ok, _unit, reader} = PacketReader.read_uint32(reader)
        {:ok, state, reader} = PacketReader.read_bits(reader, 4)
        {:ok, emote, _reader} = PacketReader.read_bits(reader, 14)
        {state, emote}
      end
    end

    test "it stands up at the first hit, runs, stands as a crab for later viewers and dies as one" do
      {guid, max, cs} = loaded_node()
      start = Map.fetch!(cs.creatures, guid).entity.position

      cs = hit(cs, guid, 10)
      # Emotes 165 (Default_Cast_Burrow_Up), then the default stand.
      assert {0, 165} in stand_states(sent())
      assert Map.fetch!(cs.creatures, guid).scurried == true
      assert_receive {:node_scurry_run, ^guid}, 2_000

      # Without a terrain file its way cannot be checked: it stays where it stood up (the way itself:
      # ScurryWayTest).
      dir = Application.get_env(:bezgelor_data, :terrain_dir)
      empty = Path.join(System.tmp_dir!(), "bezgelor_no_terrain_#{System.unique_integer([:positive])}")
      Application.put_env(:bezgelor_data, :terrain_dir, empty)

      cs =
        try do
          Creatures.scurry_run(cs, guid, now(), nil)
        after
          if dir, do: Application.put_env(:bezgelor_data, :terrain_dir, dir), else: Application.delete_env(:bezgelor_data, :terrain_dir)
        end

      node = Map.fetch!(cs.creatures, guid)
      assert Map.get(node, :move) == nil
      assert node.entity.position == start

      # A player who comes later sees it standing: no dug-in StandState, no pose.
      packets = CreatureView.packets_for(node)
      refute Enum.any?(packets, &match?({:server_entity_stand_state, _}, &1))

      # Its last hit is a death the client is told of (Default_Death).
      {{:ok, :killed, _}, _cs} = Creatures.damage(cs, guid, @attacker, max, now())
      assert :server_entity_death_state in Enum.map(sent(), &elem(&1, 0))
    end

    test "the roll is made once: a node that did not run never runs later" do
      Application.put_env(:bezgelor_world, :ore_node_scurry_chance, 0)
      {guid, _max, cs} = loaded_node()
      cs = hit(cs, guid, 10)
      Application.put_env(:bezgelor_world, :ore_node_scurry_chance, 100)
      cs = hit(cs, guid, 10)
      assert Map.fetch!(cs.creatures, guid)[:scurried] != true
      refute {0, 165} in stand_states(sent())
    end
  end
end
