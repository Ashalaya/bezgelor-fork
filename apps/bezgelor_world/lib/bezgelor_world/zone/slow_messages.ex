defmodule BezgelorWorld.Zone.SlowMessages do
  @moduledoc """
  Names the message a zone took too long over.

  A zone handles its messages one at a time, so one slow message holds up every
  message behind it: players' casts, loot and moves, and the tick, whose lateness
  shows the wait (`Telemetry.Observe.zone_tick/3`) but not its cause. This module
  times every message a zone instance handles, from the moment it takes the
  message to the end of its callback. A message that takes `threshold_ms/0` or
  longer is logged with its kind and duration and sent as
  `[:bezgelor, :zone, :slow_message]`.

  The kind is the message's shape and nothing in it: `{:cast, :player_moved}`,
  `{:call, :enter}`, `{:info, :creature_tick}`. It never carries a player's name,
  account or text.

  It runs as a `:sys` debug function installed when the zone starts
  (`debug_options/2`, given to `GenServer.start_link/3`). `GenServer` calls it on
  every message it takes (`{:in, message}`) and when the callback returns
  (`{:noreply, state}`, `{:out, reply, from, state}`). The cost is two clock reads
  a message. `config :bezgelor_world, :zone_slow_message_ms, nil` turns it off.

  A slow message also says what the zone process itself did during it: its reductions (work),
  its garbage collections (`gcs`, and whether one of them was a full sweep of the whole heap)
  and its heap size in words. They separate a stall that was work from one that was a collection
  of a large heap. They are read from `Process.info/2` once per message, at its end, and counted
  from the end of the message before (the gap between two messages is idle).

  **Message times between ticks.** A zone that calls `count_messages/0` as it starts (`Zone.Instance`
  does, while this module is on) also adds each message's time to a few counters by kind: a creature
  view diff (`{:call, :view_diff}`), the movement relay (`{:cast, :relay_from_player}`), a zone entry
  (`{:call, :enter}`) and every other message but the tick itself. The tick reads them when it is slow
  and starts them again (`Zone.TickPhases`), so a slow tick also says what the zone did since the tick
  before. They are `:counters` (no allocation), found through the process dictionary.

  A handler can name what a message was about with `note_spell/1` (the spell4 id a cast's
  `spell_execute` runs). The note is a game table id, never a player's data; it is logged as
  `spell N` and sent as `spell4_id` in the telemetry metadata, so a slow cast says which spell it
  was.
  """

  require Logger

  @default_threshold_ms 250
  @note_key :zone_slow_spell4_id

  @typedoc "What a message is, without its contents."
  @type kind :: {:cast | :call | :info, atom()}

  @doc "The threshold in ms (`config :bezgelor_world, :zone_slow_message_ms`); nil when off."
  @spec threshold_ms() :: pos_integer() | nil
  def threshold_ms,
    do: Application.get_env(:bezgelor_world, :zone_slow_message_ms, @default_threshold_ms)

  @doc "The `GenServer.start_link/3` `:debug` option for zone `{zone_id, instance_id}`: `[]` when off."
  @spec debug_options(non_neg_integer(), non_neg_integer()) :: list()
  def debug_options(zone_id, instance_id) do
    case threshold_ms() do
      ms when is_integer(ms) and ms > 0 ->
        [
          {:install,
           {&__MODULE__.debug/3,
            %{zone: {zone_id, instance_id}, threshold_us: ms * 1_000, t0: nil, kind: nil, snap: nil}}}
        ]

      _ ->
        []
    end
  end

  @doc false
  # The `:sys` debug function: `{:in, message}` starts the clock; the callback's
  # result (`:noreply` or `:out`) stops it.
  def debug(st, {:in, message}, _name) do
    Process.delete(@note_key)
    %{st | t0: System.monotonic_time(:microsecond), kind: kind(message)}
  end

  def debug(%{t0: t0} = st, event, _name)
      when is_integer(t0) and elem(event, 0) in [:noreply, :out] do
    elapsed = System.monotonic_time(:microsecond) - t0
    count(message_times(), st.kind, elapsed)
    snap = snapshot()
    if elapsed >= st.threshold_us, do: slow(st, elapsed, work(st.snap, snap))
    %{st | t0: nil, kind: nil, snap: snap}
  end

  def debug(st, _event, _name), do: st

  @doc """
  Names the spell the message being handled is about (a spell4 id), for the slow-message log.
  Cheap enough to call on every cast message; ignored for anything but an id.
  """
  @spec note_spell(term()) :: :ok
  def note_spell(spell4_id) when is_integer(spell4_id) do
    Process.put(@note_key, spell4_id)
    :ok
  end

  def note_spell(_other), do: :ok

  @doc "The spell the message being handled was noted as being about (`note_spell/1`), or nil."
  @spec noted_spell() :: non_neg_integer() | nil
  def noted_spell, do: Process.get(@note_key)

  @times_key {__MODULE__, :message_times}

  # The counters' slots: µs, then count, for each kind.
  @view_diff 1
  @relay 3
  @enter 5
  @messages 7

  @doc """
  Starts the message counters in this process (the zone, as it starts) while this module is on;
  nothing when it is off. See "Message times between ticks".
  """
  @spec count_messages() :: :ok
  def count_messages do
    case threshold_ms() do
      ms when is_integer(ms) and ms > 0 -> Process.put(@times_key, :counters.new(8, []))
      _ -> Process.delete(@times_key)
    end

    :ok
  end

  @doc "This process's message counters, or nil when it has none."
  @spec message_times() :: :counters.counters_ref() | nil
  def message_times, do: Process.get(@times_key)

  @doc "What the counters hold: µs and count for view diffs, relays, entries and other messages; nil without counters."
  @spec read_message_times(:counters.counters_ref() | nil) :: map() | nil
  def read_message_times(nil), do: nil

  def read_message_times(times) do
    %{
      view_diff_us: :counters.get(times, @view_diff),
      view_diff_count: :counters.get(times, @view_diff + 1),
      relay_us: :counters.get(times, @relay),
      relay_count: :counters.get(times, @relay + 1),
      enter_us: :counters.get(times, @enter),
      enter_count: :counters.get(times, @enter + 1),
      messages_us: :counters.get(times, @messages),
      messages_count: :counters.get(times, @messages + 1)
    }
  end

  @doc "Starts the counters again from zero (the tick, every tick). Returns `:ok`."
  @spec reset_message_times(:counters.counters_ref() | nil) :: :ok
  def reset_message_times(nil), do: :ok

  def reset_message_times(times) do
    :counters.put(times, 1, 0)
    :counters.put(times, 2, 0)
    :counters.put(times, 3, 0)
    :counters.put(times, 4, 0)
    :counters.put(times, 5, 0)
    :counters.put(times, 6, 0)
    :counters.put(times, 7, 0)
    :counters.put(times, 8, 0)
  end

  defp count(nil, _kind, _us), do: :ok
  defp count(_times, {:info, :creature_tick}, _us), do: :ok
  defp count(times, {:call, :view_diff}, us), do: add(times, @view_diff, us)
  defp count(times, {:cast, :relay_from_player}, us), do: add(times, @relay, us)
  defp count(times, {:call, :enter}, us), do: add(times, @enter, us)
  defp count(times, _kind, us), do: add(times, @messages, us)

  defp add(times, slot, us) do
    :counters.add(times, slot, us)
    :counters.add(times, slot + 1, 1)
  end

  @doc "A message's kind: `{:cast | :call | :info, tag}`, the tag being its first atom (`:other` when none)."
  @spec kind(term()) :: kind()
  def kind({:"$gen_cast", message}), do: {:cast, tag(message)}
  def kind({:"$gen_call", _from, message}), do: {:call, tag(message)}
  def kind(message), do: {:info, tag(message)}

  defp tag(message) when is_atom(message), do: message

  defp tag(message)
       when is_tuple(message) and tuple_size(message) > 0 and is_atom(elem(message, 0)),
       do: elem(message, 0)

  defp tag(_message), do: :other

  # The zone process's own counters now: reductions, minor collections since its last full
  # sweep (the count starts again at a full sweep) and heap words.
  defp snapshot do
    [reductions: reductions, garbage_collection: gc, total_heap_size: heap] =
      Process.info(self(), [:reductions, :garbage_collection, :total_heap_size])

    %{reductions: reductions, minor: Keyword.get(gc, :minor_gcs, 0), heap: heap}
  end

  # What the zone process did between two snapshots. With no earlier snapshot (the first message)
  # nothing is known and the counts are 0. A minor count that fell means a full sweep ran: the
  # collections are then at least the ones counted since it, plus the sweep itself.
  defp work(nil, now), do: %{reductions: 0, gcs: 0, full_sweep: false, heap_words: now.heap}

  defp work(before, now) do
    full? = now.minor < before.minor

    %{
      reductions: now.reductions - before.reductions,
      gcs: if(full?, do: now.minor + 1, else: now.minor - before.minor),
      full_sweep: full?,
      heap_words: now.heap
    }
  end

  defp slow(%{zone: {zone_id, instance_id}, kind: {how, tag} = kind}, elapsed_us, work) do
    {:message_queue_len, queue_len} = Process.info(self(), :message_queue_len)
    spell4_id = noted_spell()

    Logger.warning(
      "[ZoneSlow] zone #{zone_id}/#{instance_id}: #{how} #{tag} took #{div(elapsed_us, 1_000)} ms " <>
        "(queue #{queue_len}, reductions #{work.reductions}, gc #{work.gcs}" <>
        "#{if work.full_sweep, do: " incl. a full sweep"}, heap #{work.heap_words} words" <>
        "#{if spell4_id, do: ", spell #{spell4_id}"})"
    )

    :telemetry.execute(
      [:bezgelor, :zone, :slow_message],
      Map.merge(%{duration_us: elapsed_us, queue_len: queue_len}, work),
      %{zone_id: zone_id, instance_id: instance_id, kind: kind, spell4_id: spell4_id}
    )
  end
end
