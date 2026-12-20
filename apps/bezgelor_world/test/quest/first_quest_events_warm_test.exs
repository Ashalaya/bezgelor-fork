defmodule BezgelorWorld.Quest.FirstQuestEventsWarmTest do
  @moduledoc """
  The first bag change, communicator use and faction group quest accept after a start, in zone 51 with the
  real data.

  On a server started on 1.2.6 with the separate zone GC fix, the first item a player with a quest accepted
  picked up in zone 51/1 held the zone for 1.5 s (2026-12-20, `[ZoneSlow] cast quest_event took 1506 ms`, heap
  73.7 million words; plain 1.2.6 takes about 0.9 s for the same build): its
  `items_changed` built `Quest.StarterItems.by_quest/0` in the zone, reading every Creature2 row (37 million
  words). The player's first zone report (`zone_entered`, its server-started calls) built `Quest.Communicator`'s
  index there too (every CommunicatorMessages row).
  The first accept of "Reporting for Duty" (3480), a quest that asks for a faction group's kills, built
  `Quest.Relations`' faction group creatures there (every Creature2 row again: 1,979 ms at 09:57:06).
  All three are steps of `BezgelorWorld.Warmup` now, so the zone reads none of those tables.

  Measured in the zone itself: a `:sys` debug function runs a full collection before the event and one after,
  with collection tracing on in between (the words allocated are the young heap's growth between collections),
  and call tracing of `BezgelorData.Store.list/1` (a client table read whole).
  """
  use BezgelorDb.DataCase

  @moduletag timeout: 300_000

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Quest.{Communicator, Info, MemoryStore, QuestLog, Relations, StarterItems}
  alias BezgelorWorld.Warmup
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @world 51
  @instance 1
  # Darkloam Hollow (WorldZone 1578, Western Celestion).
  @pos {1792.0, -944.0, -2264.0}
  @hollow 1578
  # "Moodie Necropsy" (6661) accepted; its call "Grave Robbery" (6662) is the communicator event.
  @accepted 6661
  @call_quest 6662
  # "Reporting for Duty" (3480), an Exile's call quest that asks for a faction group's kills: its first accept
  # after a start built `Quest.Relations`' faction group creatures in the zone (2026-12-20 09:57:06: 1,979 ms,
  # 22 million reductions, heap 52 million words), for a level 50 Exile at its log-in spot (zone 122).
  @duty 3480
  @duty_pos {3692.41, -844.21, -2145.37}
  # The item picked up in the 2026-12-20 game (a Whitesprings Swarmling's drop).
  @item 14_409

  @small 100_000

  defmodule Meter do
    @moduledoc false
    # Collection and Store.list call tracing of the zone, for one message (a quest_event or quest_accept cast).

    def install(zone_pid, report_to) do
      :erlang.trace_pattern({BezgelorData.Store, :list, 1}, true, [:local])
      collector = spawn_link(fn -> collect(zone_pid, report_to) end)
      :ok = :sys.install(zone_pid, {&__MODULE__.debug/3, %{collector: collector, t0: nil}})
    end

    def debug(st, {:in, {:"$gen_cast", message}}, _name)
        when elem(message, 0) in [:quest_event, :quest_accept] do
      kind =
        if elem(message, 0) == :quest_event, do: elem(elem(message, 2), 0), else: :quest_accept

      :erlang.trace(self(), true, [:garbage_collection, :call, {:tracer, st.collector}])
      :erlang.garbage_collect()
      %{st | t0: {System.monotonic_time(:microsecond), kind}}
    end

    def debug(%{t0: {t0, kind}} = st, {:noreply, _}, _name) do
      us = System.monotonic_time(:microsecond) - t0
      :erlang.garbage_collect()
      :erlang.trace(self(), false, [:garbage_collection, :call])
      send(st.collector, {:end, kind, us})
      %{st | t0: nil}
    end

    def debug(st, _event, _name), do: st

    defp collect(zone_pid, report_to) do
      receive do
        {:end, kind, us} ->
          ref = :erlang.trace_delivered(zone_pid)
          {collections, tables} = drain(ref, [], [])
          # The forced collection before the event, the event's own, the forced one after it.
          [_start, {:end, first} | rest] = collections

          {words, _} =
            Enum.reduce(rest, {0, first[:heap_size]}, fn
              {:start, info}, {words, last} ->
                {words + max(info[:heap_size] + info[:mbuf_size] - last, 0), last}

              {:end, info}, {words, _last} ->
                {words, info[:heap_size]}
            end)

          send(report_to, {:measured, kind, %{words: words, ms: us / 1000, tables: tables}})
          collect(zone_pid, report_to)
      end
    end

    defp drain(ref, collections, tables) do
      receive do
        {:trace, _, start, info} when start in [:gc_minor_start, :gc_major_start] ->
          drain(ref, [{:start, info} | collections], tables)

        {:trace, _, stop, info} when stop in [:gc_minor_end, :gc_major_end] ->
          drain(ref, [{:end, info} | collections], tables)

        {:trace, _, :call, {BezgelorData.Store, :list, [table]}} ->
          drain(ref, collections, [table | tables])

        {:trace_delivered, _, ^ref} ->
          {Enum.reverse(collections), Enum.reverse(tables)}
      end
    end
  end

  # The tables the server builds at start-up (config/test.exs turns the start-up run off).
  setup do
    Warmup.run()
    on_exit(fn -> :erlang.trace_pattern({BezgelorData.Store, :list, 1}, false, [:local]) end)
    :ok
  end

  test "without the two steps, the zone reads the calls and the creatures whole" do
    :persistent_term.erase({StarterItems, :by_quest})
    Communicator.reset()

    %{zone_entered: zone, items_changed: items} = first_events()

    assert :communicator_messages in zone.tables
    assert :creatures_full in items.tables
    assert items.words > 10_000_000
  end

  test "after Warmup.run/0 the first zone report, bag change and communicator call read no table" do
    %{zone_entered: zone, items_changed: items, communicator: call} = first_events()

    assert zone.tables == []
    assert items.tables == []
    assert call.tables == []

    assert zone.words < @small,
           "first zone_entered allocated #{zone.words} words (#{zone.ms} ms)"

    assert items.words < @small,
           "first items_changed allocated #{items.words} words (#{items.ms} ms)"

    # A call that changes the log looks again at the gates of the zone's 29,886 creatures
    # (Zone.VisibilityGates, about 1.3 million words), as every change of a quest log does.
    assert call.words < 2_000_000,
           "first communicator allocated #{call.words} words (#{call.ms} ms)"
  end

  test "without the faction group step, the first accept of a faction group kill quest reads the creatures whole" do
    :persistent_term.erase({Relations, :faction_group_creatures})

    accept = first_accept()

    assert accept.state == QuestLog.state(:accepted)
    assert :creatures_full in accept.tables
    assert accept.words > 10_000_000
  end

  test "after Warmup.run/0 the first accept of a faction group kill quest reads no table" do
    accept = first_accept()

    assert accept.state == QuestLog.state(:accepted)
    assert accept.tables == []

    # As every change of a quest log, the gates of the zone's creatures are looked at again (about 1.3
    # million words).
    assert accept.words < 2_000_000,
           "first quest_accept allocated #{accept.words} words (#{accept.ms} ms)"
  end

  # Zone 51/1 with a level 9 Exile with a quest accepted and the item in its bags: its first zone report, then
  # its first items_changed and its first communicator call, as `%{kind => %{words, ms, tables}}`.
  defp first_events do
    character = character()
    {:ok, info} = Info.get(@accepted)

    MemoryStore.save_quest(character.id, %{
      id: @accepted,
      state: QuestLog.state(:accepted),
      flags: QuestLog.tracked_flag(),
      objectives: List.duplicate(0, length(info.objectives))
    })

    {zone_pid, guid} = enter_zone(character, 9, 1, @pos)

    {:ok, model} = Inventory.create(Inventory.load(character.id), @item, 1, :loot)
    {:ok, _} = Inventory.commit(model)

    Meter.install(zone_pid, self())

    events = [
      {:zone_entered, @hollow},
      {:items_changed, [@item]},
      {:communicator, @call_quest, true}
    ]

    for event <- events, into: %{} do
      GenServer.cast(zone_pid, {:quest_event, guid, event})
      assert_receive {:measured, kind, measured}, 120_000
      {kind, measured}
    end
  end

  # Zone 51/1 with a level 50 Exile (race 1, class 2, as the 09:57 player) with "Reporting for Duty"
  # Mentioned (its call came), at the 09:57 player's log-in spot: its first accept of the quest, as
  # `%{words, ms, tables, state}` (the quest's state after it).
  defp first_accept do
    character = character(2, 122)

    MemoryStore.save_quest(character.id, %{
      id: @duty,
      state: QuestLog.state(:mentioned),
      flags: 0,
      objectives: []
    })

    {zone_pid, guid} = enter_zone(character, 50, 2, @duty_pos)
    Meter.install(zone_pid, self())

    GenServer.cast(zone_pid, {:quest_accept, guid, @duty, 300, 0})
    assert_receive {:measured, :quest_accept, measured}, 120_000

    state =
      case MemoryStore.dump(character.id).quests[@duty] do
        %{state: state} -> state
        _ -> nil
      end

    Map.put(measured, :state, state)
  end

  # Starts zone 51/1 and enters `character` at `position` as a player of `level` and `class` (race 1, Exile).
  defp enter_zone(character, level, class, position) do
    {:ok, _} = InstanceSupervisor.start_instance(@world, @instance, %{id: @world, name: "Alizar"})
    zone_pid = GenServer.whereis(Instance.via_tuple(@world, @instance))

    on_exit(fn ->
      InstanceSupervisor.stop_instance(@world, @instance)
      MemoryStore.reset(character.id)
    end)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: level,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      # Enough not to die to the creatures that spawn there (a Darkloam Gatherer in the hollow).
      health: 10_000_000,
      max_health: 10_000_000
    }

    char = %{id: character.id, class: class, race: 1, level: level, total_xp: 0, faction_id: 167}

    # The zone loads its spawns first: the entry waits for that.
    :ok = GenServer.call(zone_pid, {:enter, entity, char, sink()}, 300_000)
    {zone_pid, guid}
  end

  defp character(class \\ 1, world_zone_id \\ @hollow) do
    {:ok, account} =
      Accounts.create_account(
        "warmq#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "Warm", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Warmq#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: class,
        faction_id: 167,
        world_id: @world,
        world_zone_id: world_zone_id
      })

    character
  end

  # The player's connection: takes whatever the zone sends it.
  defp sink do
    spawn_link(fn ->
      loop = fn loop ->
        receive do
          _ -> loop.(loop)
        end
      end

      loop.(loop)
    end)
  end
end
