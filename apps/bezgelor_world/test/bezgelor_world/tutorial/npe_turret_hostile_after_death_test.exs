defmodule BezgelorWorld.Tutorial.NpeTurretHostileAfterDeathTest do
  @moduledoc """
  The Exile lane's Sim-Turret (Creature2 73494, Friendly To All 219) showed as an ally while it
  fought the player, after the player died in the tutorial (in-game reports 122 and 2031: the
  turret in combat with the reporter, leash point set).

  The client shows a creature as hostile to the player only while the creature's threat map holds
  the player with a non-zero value (`Unit::GetDispositionTo`, WildStar64.exe 0x14045a950); with no
  entry it reads the factions, and 219 is not hostile. ServerEntityTargetUnit (0x0908) and
  ServerEntityThreatUpdate (0x090A) write that map through one function (0x14045bdc0: a value sets
  the target's entry, 0 erases it). This test replays both messages the player's connection
  receives as the client would, and checks the turret is hostile on the client whenever the server
  has it fighting the player: on the first approach, and again after the player dies, wakes where
  they fell and stands in front of it once more. Between the two the dead player leaves its threat
  map, as the server drops them from the fight.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Ability.Wallet
  alias BezgelorWorld.Death
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.{Encounter, EncounterSpec}
  alias BezgelorWorld.Scripts.TutorialMap

  @turret 73_494
  # The lane's first turret (captured spawn 197) and in-game report 72's position in front of it.
  @turret_spot {-112.69, -864.691, 470.817}
  @in_front {-128.5, -865.2, 451.1}
  @far {-150.0, -860.0, 380.0}

  setup do
    saved =
      for key <- [:death_penalty, :death_overrides, :ability_store],
          do: {key, Application.get_env(:bezgelor_world, key)}

    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Application.put_env(:bezgelor_world, :death_penalty, :gentle)
    Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 0})

    on_exit(fn ->
      for {key, value} <- saved,
          do:
            if(value == nil,
              do: Application.delete_env(:bezgelor_world, key),
              else: Application.put_env(:bezgelor_world, key, value)
            )
    end)

    id = 63_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    Wallet.set_memory(id, 1_000)

    bindings =
      for {_source, spec} <- EncounterSpec.load_instance_encounters(),
          spec.creature_id in [@turret, 74_862],
          do: {:creature, [spec.creature_id], Encounter, spec}

    zone =
      start_zone(
        world_id: 3460,
        instance_id: 731_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, TutorialMap, nil} | bindings]
      )

    conn = connection()

    guid =
      enter(zone, conn,
        id: id,
        position: @far,
        character: [faction_id: 167, race: 1, class: 1, level: 1],
        health: 100_000,
        luck: false
      )

    [turret | _] =
      eventually(
        fn -> match?([_ | _], l = creatures_of(zone, @turret, @turret_spot, 3.0)) && l end,
        2_000
      ) ||
        flunk("no turret")

    # A captured spawn's viewers are registered by the player's own connection as its view syncs
    # (the client's ServerEntityCreate); this test connection is made one by hand.
    BezgelorWorld.CreatureViewers.add(turret.entity.guid, conn)
    on_exit(fn -> BezgelorWorld.CreatureViewers.remove(turret.entity.guid, conn) end)
    {:ok, zone: zone, guid: guid, turret: turret.entity.guid}
  end

  defp stand(zone, guid, {x, _, z} = at) do
    {tx, _, tz} = @turret_spot
    Instance.player_moved(zone, guid, at, {:math.atan2(-(tx - x), -(tz - z)), 0.0, 0.0})
    _ = Instance.info(zone)
  end

  # Is the turret fighting the player on the server?
  defp fighting?(zone, turret, guid) do
    case Instance.get_creature(zone, turret) do
      %{ai: %{state: :combat, threat_table: table}} -> Map.has_key?(table, guid)
      _ -> false
    end
  end

  # The turret's threat map as the client keeps it: each 0x0908 and 0x090A about the turret sets
  # its target's entry to the threat it carries, or erases it for 0 (0x14045bdc0).
  defp replay(map, turret) do
    receive do
      {:sent, op, data, _verdict}
      when op in [:server_entity_target_unit, :server_entity_threat_update] ->
        replay(apply_threat(map, turret, data), turret)

      {:sent, _op, _data, _verdict} ->
        replay(map, turret)
    after
      0 -> map
    end
  end

  defp apply_threat(map, turret, data) do
    {:ok, unit, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, target, r} = PacketReader.read_uint32(r)
    {:ok, threat, _} = PacketReader.read_uint32(r)

    cond do
      unit != turret or target == 0 -> map
      threat == 0 -> Map.delete(map, target)
      true -> Map.put(map, target, threat)
    end
  end

  # Replays the connection's packets until `done?` holds for the client's map (and the zone), or
  # `timeout` passes; returns the map.
  defp replay_until(map, turret, timeout, done?) do
    deadline = System.monotonic_time(:millisecond) + timeout
    replay_until(map, turret, deadline, done?, :loop)
  end

  defp replay_until(map, turret, deadline, done?, :loop) do
    map = replay(map, turret)

    cond do
      done?.(map) ->
        map

      System.monotonic_time(:millisecond) > deadline ->
        map

      true ->
        Process.sleep(50)
        replay_until(map, turret, deadline, done?, :loop)
    end
  end

  test "the turret is hostile on the client whenever it fights the player, before and after the player dies",
       %{zone: zone, guid: guid, turret: turret} do
    # The first approach: the turret takes the player on, and the client holds the player's entry.
    stand(zone, guid, @in_front)

    assert eventually(fn -> fighting?(zone, turret, guid) end, 6_000),
           "the turret never fought the player"

    map = replay_until(%{}, turret, 2_000, &(Map.get(&1, guid, 0) > 0))
    assert fighting?(zone, turret, guid)

    assert Map.get(map, guid, 0) > 0,
           "fighting the player, but not hostile on the client: #{inspect(map)}"

    # The player dies: the turret drops them, and the client forgets the entry.
    assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)

    assert eventually(fn -> not fighting?(zone, turret, guid) end, 3_000),
           "the turret kept fighting a dead player"

    map = replay_until(map, turret, 2_000, &(not Map.has_key?(&1, guid)))
    refute Map.has_key?(map, guid)

    # Wake Here, where they fell, then in front of the turret again: hostile once more.
    Instance.resurrect(zone, guid, Death.flag(:wake_here))

    assert eventually(
             fn -> match?({:ok, %{health: h}} when h > 0, Instance.get_entity(zone, guid)) end,
             3_000
           ),
           "never woke"

    stand(zone, guid, @far)
    stand(zone, guid, @in_front)

    assert eventually(fn -> fighting?(zone, turret, guid) end, 8_000),
           "the turret did not take the woken player on"

    map = replay_until(map, turret, 2_000, &(Map.get(&1, guid, 0) > 0))
    assert fighting?(zone, turret, guid)

    assert Map.get(map, guid, 0) > 0,
           "fighting the woken player, but not hostile on the client: #{inspect(map)}"

    # And it stays so through the fight: a second later, nothing has erased it.
    Process.sleep(1_000)
    map = replay(map, turret)

    if fighting?(zone, turret, guid),
      do: assert(Map.get(map, guid, 0) > 0, "the entry was erased mid-fight: #{inspect(map)}")
  end
end
