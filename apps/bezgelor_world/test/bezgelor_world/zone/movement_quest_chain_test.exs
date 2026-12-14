defmodule BezgelorWorld.Zone.MovementQuestChainTest do
  @moduledoc """
  A step that does nothing for a player's quests must not run what a quest log change runs. What movement was
  also doing, unasked, must still happen: a hidden unit comes back when it is of use again for a reason no quest
  update announces (its next life, a record that ran out, the unit gone, an event's record), and a designed call or
  a level the log did not bring about itself is still noticed.
  """
  # Not async: counts calls node-wide and uses a fixed character.
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @character_id 4347
  @pos {4125.596, -686.9635, -5246.481}

  setup do
    world_id = 960_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(@character_id)
    end)

    {:ok, zone: {world_id, 1}, w: world_id, pid: pid}
  end

  defp at(n), do: {elem(@pos, 0) + n * 1.0, elem(@pos, 1), elem(@pos, 2)}

  defp spawn_creature(w, creature_id, position) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, w)

    :ok =
      Instance.update_creature({w, 1}, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: 100}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 0})
        |> Map.put(:spawn_position, position)
      end)

    guid
  end

  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          other -> send(test, {:conn, other})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone) do
    guid = EntityId.player(@character_id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: "Walker",
      level: 4,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{id: @character_id, class: 1, race: 1, level: 4, total_xp: 0, faction_id: 167}
    :ok = Instance.enter(zone, player, character, connection())
    guid
  end

  defp save(quest_id, objectives) do
    MemoryStore.save_quest(@character_id, %{
      id: quest_id,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })
  end

  defp walk(zone, guid, step) do
    Instance.player_moved(zone, guid, at(rem(step, 20) * 0.5 + 0.25), nil)
    _ = Instance.info(zone)
  end

  defp state(pid), do: :sys.get_state(pid)
  defp change(pid, fun), do: :sys.replace_state(pid, fun)

  defp hidden?(pid, guid, unit),
    do: MapSet.member?(state(pid).player_info[guid][:hidden_units] || MapSet.new(), unit)

  # The unit's key in the used-unit records, as the zone makes it.
  defp unit_ref(pid, unit) do
    c = state(pid).zone_creatures.creatures[unit]
    {x, y, z} = c.spawn_position

    {c.entity.creature_id,
     Enum.map([x, y, z], &Float.round(&1 / 1, 1)) ++ [Map.get(c, :incarnation, 0)]}
  end

  # A unit an event objective counted for this player, and so out of their view: the record is the zone's,
  # nothing in the player's quest log.
  defp event_hidden(pid, guid, unit) do
    key = unit_ref(pid, unit)
    later = System.monotonic_time(:millisecond) + 600_000

    change(pid, fn s ->
      s = Map.put(s, :event_units, %{guid => [{999_999, key, later}]})
      update_in(s.player_info[guid], &Map.put(&1, :hidden_units, MapSet.new([unit])))
    end)

    key
  end

  defp calls(mfa) do
    {:call_count, n} = :erlang.trace_info(mfa, :call_count)
    n
  end

  test "walking with nothing to count runs no quest change chain and looks at hidden units once a second at most",
       %{zone: zone, w: w, pid: pid} do
    # (a quest in the log, of other units)
    save(3781, [0])
    unit = spawn_creature(w, 24_251, at(1))
    guid = enter(zone)
    walk(zone, guid, 1)
    event_hidden(pid, guid, unit)
    walk(zone, guid, 2)

    designed = {PlayerQuests, :designed_calls, 2}
    looked = {PlayerQuests, :unit_recorded?, 2}
    for mfa <- [designed, looked], do: :erlang.trace_pattern(mfa, true, [:call_count])

    on_exit(fn ->
      for mfa <- [designed, looked], do: :erlang.trace_pattern(mfa, false, [:call_count])
    end)

    started = System.monotonic_time(:millisecond)
    for step <- 3..42, do: walk(zone, guid, step)
    seconds = div(System.monotonic_time(:millisecond) - started, 1_000) + 1

    assert hidden?(pid, guid, unit)
    assert calls(designed) == 0, "designed_calls ran #{calls(designed)} times in 40 steps"

    assert calls(looked) <= seconds,
           "the hidden unit was looked at #{calls(looked)} times in #{seconds} s"
  end

  test "an event's record that runs out shows the unit again while the player walks", %{
    zone: zone,
    w: w,
    pid: pid
  } do
    unit = spawn_creature(w, 24_251, at(1))
    guid = enter(zone)
    walk(zone, guid, 1)
    key = event_hidden(pid, guid, unit)
    walk(zone, guid, 2)
    assert hidden?(pid, guid, unit)

    change(
      pid,
      &Map.put(&1, :event_units, %{
        guid => [{999_999, key, System.monotonic_time(:millisecond) - 1}]
      })
    )

    # One step and then standing: still shown, within the second.
    walk(zone, guid, 3)
    assert_receive {:conn, {:unhide_creature, ^unit}}, 1_500
    refute hidden?(pid, guid, unit)
  end

  test "a unit's next life shows it again while the player walks", %{zone: zone, w: w, pid: pid} do
    unit = spawn_creature(w, 24_251, at(1))
    guid = enter(zone)
    walk(zone, guid, 1)
    event_hidden(pid, guid, unit)
    walk(zone, guid, 2)
    assert hidden?(pid, guid, unit)

    send(pid, {:respawn_creature, unit})
    _ = Instance.info(zone)
    walk(zone, guid, 3)
    assert_receive {:conn, {:unhide_creature, ^unit}}, 1_500
    refute hidden?(pid, guid, unit)
  end

  test "a quest record that runs out with no timer of its own shows the unit again", %{
    zone: zone,
    w: w,
    pid: pid
  } do
    save(5593, [0, 0])
    unit = spawn_creature(w, 24_251, at(1))
    guid = enter(zone)
    walk(zone, guid, 1)
    key = unit_ref(pid, unit)

    change(pid, fn s ->
      update_in(s.player_info[guid], fn info ->
        quest =
          Map.put(info.quests.quests[5593], :used_units, [
            {8247, key, System.system_time(:millisecond) - 5_000}
          ])

        info
        |> Map.put(:quests, %{info.quests | quests: Map.put(info.quests.quests, 5593, quest)})
        |> Map.put(:hidden_units, MapSet.new([unit]))
      end)
    end)

    walk(zone, guid, 2)
    assert hidden?(pid, guid, unit)

    # The record's period passes (here: made shorter than its age), which changes nothing of the player's.
    Instance.update_creature(zone, unit, &put_in(&1.spawn_def[:respawn_time_ms], 1_000))
    walk(zone, guid, 3)
    assert_receive {:conn, {:unhide_creature, ^unit}}, 1_500
    refute hidden?(pid, guid, unit)
  end

  test "a hidden unit that is gone from the zone is forgotten while the player walks",
       %{zone: zone, w: w, pid: pid} do
    unit = spawn_creature(w, 24_251, at(1))
    guid = enter(zone)
    walk(zone, guid, 1)
    event_hidden(pid, guid, unit)
    walk(zone, guid, 2)

    change(pid, fn s -> update_in(s.zone_creatures.creatures, &Map.delete(&1, unit)) end)
    walk(zone, guid, 3)
    assert_receive {:conn, {:unhide_creature, ^unit}}, 1_500
    refute hidden?(pid, guid, unit)
  end

  test "a quest log changed by another hand is taken up at the next step, at once", %{
    zone: zone,
    w: w,
    pid: pid
  } do
    save(5593, [0, 0])
    unit = spawn_creature(w, 24_251, at(1))
    guid = enter(zone)
    walk(zone, guid, 1)
    key = unit_ref(pid, unit)

    used = fn s ->
      update_in(s.player_info[guid], fn info ->
        quest =
          Map.put(info.quests.quests[5593], :used_units, [
            {8247, key, System.system_time(:millisecond)}
          ])

        info
        |> Map.put(:quests, %{info.quests | quests: Map.put(info.quests.quests, 5593, quest)})
        |> Map.put(:hidden_units, MapSet.new([unit]))
      end)
    end

    change(pid, used)
    walk(zone, guid, 2)
    assert hidden?(pid, guid, unit)

    change(pid, fn s -> update_in(s.player_info[guid], &Map.put(&1, :quests, QuestLog.new())) end)
    walk(zone, guid, 3)
    refute hidden?(pid, guid, unit)
  end

  # The data file holds no designed call since issue 986: the record 1.2.1 shipped for 8944, put in place for
  # this test (BezgelorWorld.Quest.DesignedCallsTest).
  test "a designed call and a level that arrived without a quest update are noticed at the next step",
       %{zone: zone, pid: pid} do
    from_file = fn ->
      :persistent_term.erase({BezgelorWorld.Quest.DesignedCalls, :all})
      BezgelorWorld.Quest.Info.reset()
    end

    :persistent_term.put({BezgelorWorld.Quest.DesignedCalls, :all}, [
      %{
        id: "designed-8944",
        questIdDelivered: 8944,
        worldZoneId: 35,
        minLevel: 4,
        factionId: 167,
        quest00: 8944,
        state00: 0,
        questPrerequisiteId: 0
      }
    ])

    BezgelorWorld.Quest.Info.reset()
    on_exit(from_file)

    guid = enter(zone)
    walk(zone, guid, 1)

    assert QuestLog.quest_state(state(pid).player_info[guid].quests || QuestLog.new(), 8944) ==
             nil

    # Northern Wilds (WorldZone 35): the designed call 8944.
    change(pid, fn s -> update_in(s.player_info[guid], &Map.put(&1, :world_zone_id, 35)) end)
    walk(zone, guid, 2)

    assert QuestLog.quest_state(state(pid).player_info[guid].quests, 8944) ==
             QuestLog.state(:achieved)

    change(pid, fn s -> update_in(s.player_info[guid].character, &Map.put(&1, :level, 5)) end)
    walk(zone, guid, 3)
    assert state(pid).entities[guid].level == 5
  end
end
