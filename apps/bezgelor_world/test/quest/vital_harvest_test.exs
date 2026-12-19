defmodule BezgelorWorld.Quest.VitalHarvestTest do
  @moduledoc """
  "Vital Harvest" (Dominion, level 19, Auroria, quest 6215): "Feed Famished Farmers at the Bingberry
  Distillery" (QuestObjective 9447: ActivateEntity, `data` 0, TargetGroup 3279 = Famished Farmer
  27490 and 27491, count 6, sequential after 9460, collect the Fresh Bingberries). The farmers have
  no activate spell, so the client offers nothing to press on them, and no quest was ever completed
  (player reports 339, 433, 1128: "You cannot click on the famished farmers"). The quest's own spell,
  Spell4 32541 "Q6215 - bingberry toss" (a player tooltip, 5 m, its cast group TargetGroup 3059 = the
  two farmers), is granted by no client table. It is linked to 9447 as a designed quest ability
  (`BezgelorWorld.Quest.ZoneAbilities`, docs/design/designed-values.md, "Quest abilities"): on the
  tracker while the step is open, a cast within 5 m of a farmer feeds that one.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}

  @quest 6215
  @feed 9447
  @toss 32_541
  @farmer 27_490
  # A Famished Farmer at the Bingberry Distillery, Auroria (creature_spawns.json, world 22); the
  # nearest other farmer is 33 m away.
  @farmer_at {-1715.598, -923.0801, -1162.788}
  # CastResult SpellPreRequisites.
  @prerequisites 0x11

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  test "the toss is the ability of the feeding step, reaching 5 m" do
    assert ZoneAbilities.spell_for(@feed) == @toss
    assert ZoneAbilities.objectives_of(@toss) == [@feed]
    assert ZoneAbilities.radius(@toss) == 5.0
    # The generated links are unchanged.
    assert ZoneAbilities.spell_for(10_392) == 34_493
  end

  test "on the tracker once the berries are collected, until six farmers are fed" do
    # Sequential: not while the berries are still to collect.
    refute {@toss, @feed} in Abilities.wanted(log([0, 0]))
    assert {@toss, @feed} in Abilities.wanted(log([1, 0]))
    assert Abilities.allowed?(log([1, 5]), @toss)
    refute {@toss, @feed} in Abilities.wanted(log([1, 6]))
  end

  describe "at the Bingberry Distillery" do
    setup do
      id = 74_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [1, 0], reset: nil})

      zone =
        start_zone(world_id: 22, instance_id: 840_000 + System.unique_integer([:positive]))

      {:ok, id: id, zone: zone}
    end

    test "a toss within 5 m feeds the farmer, once", %{id: id, zone: zone} do
      {x, y, z} = @farmer_at
      guid = enter(zone, connection(), id: id, position: {x + 3.0, y, z}, character: [level: 19])
      assert [_] = creatures_of(zone, @farmer, @farmer_at, 1.0)
      collect_packets(200)

      press(zone, guid)
      assert eventually(fn -> objectives(id) == [1, 1] end, 3_000)

      # That farmer is fed: a second toss there finds no hungry farmer in reach.
      collect_packets(100)
      press(zone, guid, 8)
      assert {8, @toss, @prerequisites} in cast_results(collect_packets(300))
      assert objectives(id) == [1, 1]
    end

    test "a toss 10 m away is refused", %{id: id, zone: zone} do
      {x, y, z} = @farmer_at
      guid = enter(zone, connection(), id: id, position: {x + 10.0, y, z}, character: [level: 19])
      collect_packets(200)

      press(zone, guid)
      assert {7, @toss, @prerequisites} in cast_results(collect_packets(300))
      Process.sleep(1_000)
      assert objectives(id) == [1, 0]
    end
  end

  describe "a refused toss says where the player stood" do
    import ExUnit.CaptureLog

    setup do
      Logger.put_module_level(Instance, :info)
      on_exit(fn -> Logger.delete_module_level(Instance) end)
      id = 74_500 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [1, 0], reset: nil})
      zone = start_zone(world_id: 22, instance_id: 841_000 + System.unique_integer([:positive]))
      {:ok, id: id, zone: zone}
    end

    test "the log line holds the player's position and the distance to the nearest farmer", %{id: id, zone: zone} do
      {x, y, z} = @farmer_at
      guid = enter(zone, connection(), id: id, position: {x + 10.0, y, z}, character: [level: 19])
      assert [farmer] = creatures_of(zone, @farmer, @farmer_at, 1.0)
      collect_packets(200)

      log = capture_log(fn -> press(zone, guid) end)

      assert log =~ "none of its units within 5.0 m"
      assert log =~ "player at {#{Float.round(x + 10.0, 1)}, #{Float.round(y, 1)}, #{Float.round(z, 1)}}"
      assert log =~ "nearest candidate unit #{farmer.entity.guid} (creature #{@farmer}) 10.0 m away"
    end

    test "with no candidate unit anywhere near it says so", %{id: id, zone: zone} do
      {x, y, z} = @farmer_at
      guid = enter(zone, connection(), id: id, position: {x + 400.0, y, z}, character: [level: 19])
      collect_packets(200)

      log = capture_log(fn -> press(zone, guid) end)
      assert log =~ "no candidate unit within 200.0 m"
    end
  end

  describe "the reported situation (issue 961)" do
    # Report 1735: a level 18 Dominion player at the Bingberry Distillery, 9447 at 0/6, targeting a
    # Famished Farmer 1 m away. Six different farmers of both kinds (27490, 27491) are fed in turn
    # (creature_spawns.json, world 22; each more than 5 m from the others).
    @reported_at {-1698.3, -921.8, -1107.7}
    @toss_cooldown 8_100
    @farmers [
      {27_490, {-1699.059, -921.7319, -1107.807}},
      {27_491, {-1674.087, -921.0126, -1105.563}},
      {27_491, {-1723.858, -921.7015, -1107.925}},
      {27_490, {-1697.284, -921.5264, -1135.514}},
      {27_491, {-1740.167, -922.4572, -1083.502}},
      {27_490, {-1719.652, -923.8984, -1067.557}}
    ]

    setup do
      id = 75_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [1, 0], reset: nil})

      zone = start_zone(world_id: 22, instance_id: 842_000 + System.unique_integer([:positive]))
      {:ok, id: id, zone: zone}
    end

    @tag timeout: 120_000
    test "tossing to six farmers in turn feeds each and achieves the quest", %{id: id, zone: zone} do
      guid =
        enter(zone, connection(),
          id: id,
          position: @reported_at,
          character: [level: 18, faction_id: 166]
        )

      collect_packets(200)

      @farmers
      |> Enum.with_index(1)
      |> Enum.each(fn {{creature_id, {x, y, z} = at}, fed} ->
        assert [farmer] = creatures_of(zone, creature_id, at, 1.0)

        if fed > 1 do
          # The toss has an 8 s cooldown (spells.json 32541). The distillery is on a battlefront,
          # and a test player standing idle there that long is killed, so the player waits it out
          # 400 m away, then steps up to the next farmer.
          Instance.player_moved(zone, guid, {x + 400.0, y, z}, nil)
          Process.sleep(@toss_cooldown)
          Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)
        end

        Instance.cast_objective_ability(zone, guid, %{
          spell4_id: @toss,
          target_id: farmer.entity.guid,
          client_cast_id: 20 + fed
        })

        assert eventually(fn -> objectives(id) == [1, fed] end, 3_000),
               "farmer #{fed} (#{creature_id} at #{inspect(at)}) was not fed: #{inspect(objectives(id))}"
      end)

      assert (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:state] ==
               QuestLog.state(:achieved)
    end
  end

  defp press(zone, guid, client_cast_id \\ 7) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @toss,
      target_id: 0,
      client_cast_id: client_cast_id
    })

    _ = Instance.info(zone)
  end

  defp cast_results(packets) do
    for {:server_spell_cast_result, data} <- packets do
      {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
      {:ok, result, _} = PacketReader.read_bits(r, 9)
      {cast_id, spell4_id, result}
    end
  end
end
