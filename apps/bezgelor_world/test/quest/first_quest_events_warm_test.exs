defmodule BezgelorWorld.Quest.FirstQuestEventsWarmTest do
  @moduledoc """
  The first bag change and the first communicator use after a start, in zone 51 with the real data.

  On a server started on 1.2.6 with the separate zone GC fix, the first item a player with a quest accepted
  picked up in zone 51/1 held the zone for 1.5 s (2026-12-20, `[ZoneSlow] cast quest_event took 1506 ms`, heap
  73.7 million words; plain 1.2.6 takes about 0.9 s for the same build): its
  `items_changed` built `Quest.StarterItems.by_quest/0` in the zone, reading every Creature2 row (37 million
  words). The player's first zone report (`zone_entered`, its server-started calls) built `Quest.Communicator`'s
  index there too (every CommunicatorMessages row).
  Both are steps of `BezgelorWorld.Warmup` now, so the zone reads neither table.

  Measured in the zone itself: a `:sys` debug function runs a full collection before the event and one after,
  with collection tracing on in between (the words allocated are the young heap's growth between collections),
  and call tracing of `BezgelorData.Store.list/1` (a client table read whole).
  """
  use BezgelorDb.DataCase

  @moduletag timeout: 300_000

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Quest.{Communicator, Info, MemoryStore, QuestLog, StarterItems}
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
  # The item picked up in the 2026-12-20 game (a Whitesprings Swarmling's drop).
  @item 14_409

  @small 100_000

  defmodule Meter do
    @moduledoc false
    # Collection and Store.list call tracing of the zone, for one message (a quest_event cast).

    def install(zone_pid, report_to) do
      :erlang.trace_pattern({BezgelorData.Store, :list, 1}, true, [:local])
      collector = spawn_link(fn -> collect(zone_pid, report_to) end)
      :ok = :sys.install(zone_pid, {&__MODULE__.debug/3, %{collector: collector, t0: nil}})
    end

    def debug(st, {:in, {:"$gen_cast", {:quest_event, _guid, event}}}, _name) do
      :erlang.trace(self(), true, [:garbage_collection, :call, {:tracer, st.collector}])
      :erlang.garbage_collect()
      %{st | t0: {System.monotonic_time(:microsecond), elem(event, 0)}}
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
      level: 9,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      # Enough not to die to the Darkloam Gatherer that spawns here.
      health: 10_000_000,
      max_health: 10_000_000
    }

    char = %{id: character.id, class: 1, race: 1, level: 9, total_xp: 0, faction_id: 167}

    # The zone loads its spawns first: the entry waits for that.
    :ok = GenServer.call(zone_pid, {:enter, entity, char, sink()}, 300_000)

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

  defp character do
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
        class: 1,
        faction_id: 167,
        world_id: @world,
        world_zone_id: @hollow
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
