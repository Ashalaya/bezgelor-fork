defmodule BezgelorWorld.Zone.CreatureIndex do
  @moduledoc """
  The switch and the check for the spatial index behind `Zone.Creatures.in_range/5`.

    * **use** (config `:creature_index`, `use: false` in the release): `in_range/5` answers from the index.
      Off, it walks every creature, as before the index. The index is kept up to date either way, so
      switching needs no rebuild.
    * **check_every** (default 0, off): one query in N is run both ways. A mismatch is logged at most once
      every 10 s per node, with creature ids and positions only, and counted. The answer given is always the
      full walk's. With `use` off this is a shadow run: the index is compared and never served.

  Settings are read from config on first use and can be changed at run time (`/c creature index ...`), with
  no restart. Counters: `/c creature index status`.
  """

  require Logger

  @settings_key {__MODULE__, :settings}
  @counters_key {__MODULE__, :counters}
  @log_interval_ms 10_000
  # Counter slots.
  @checks 1
  @mismatches 2
  @last_log 3

  @type settings :: %{use: boolean(), check_every: non_neg_integer()}

  @doc "The current settings: `%{use: boolean, check_every: n}`."
  @spec settings() :: settings()
  def settings do
    case :persistent_term.get(@settings_key, nil) do
      nil ->
        config = Application.get_env(:bezgelor_world, :creature_index, [])

        s = %{
          use: Keyword.get(config, :use, false) == true,
          check_every: max(Keyword.get(config, :check_every, 0), 0)
        }

        :persistent_term.put(@settings_key, s)
        s

      s ->
        s
    end
  end

  @doc "Set the settings at run time (no restart). `check_every` 0 turns the check off."
  @spec put_settings(boolean(), non_neg_integer()) :: settings()
  def put_settings(use?, check_every)
      when is_boolean(use?) and is_integer(check_every) and check_every >= 0 do
    s = %{use: use?, check_every: check_every}
    :persistent_term.put(@settings_key, s)
    s
  end

  @doc "Whether this query is one of the sampled ones to check (a 1 in `check_every` chance)."
  @spec sample?(pos_integer()) :: boolean()
  def sample?(check_every) when is_integer(check_every) and check_every > 0,
    do: :rand.uniform(check_every) == 1

  @doc """
  Compare an index answer with the full walk's (both lists of creature states, positions already where
  they are now). Returns `:ok`, or `:mismatch` after logging and counting it.
  """
  @spec check(non_neg_integer(), [map()], [map()]) :: :ok | :mismatch
  def check(world_id, walked, indexed) do
    counters = counters()
    :atomics.add(counters, @checks, 1)

    if key(walked) == key(indexed) do
      :telemetry.execute([:bezgelor, :creature_index, :check], %{count: 1, mismatches: 0}, %{
        world_id: world_id
      })

      :ok
    else
      :atomics.add(counters, @mismatches, 1)

      :telemetry.execute([:bezgelor, :creature_index, :check], %{count: 1, mismatches: 1}, %{
        world_id: world_id
      })

      log_mismatch(world_id, walked, indexed)
      :mismatch
    end
  end

  defp key(creatures),
    do: creatures |> Enum.map(&{&1.entity.guid, &1.entity.position}) |> Enum.sort()

  defp log_mismatch(world_id, walked, indexed) do
    counters = counters()
    now = System.monotonic_time(:millisecond)
    last = :atomics.get(counters, @last_log)

    if last == 0 or now - last >= @log_interval_ms do
      :atomics.put(counters, @last_log, max(now, 1))
      differing = (key(walked) -- key(indexed)) ++ (key(indexed) -- key(walked))

      Logger.warning(
        "[CreatureIndex] world #{world_id}: in_range/5 index and full walk differ for " <>
          "#{length(differing)} creature(s): " <>
          Enum.map_join(Enum.take(differing, 8), ", ", fn {guid, position} ->
            "guid #{guid} at #{inspect(position)}"
          end) <> " (further mismatches counted, not logged)"
      )
    end
  end

  @doc "Run `/c creature index ...`. Returns the reply text."
  @spec run([String.t()]) :: String.t()
  def run(["status"]) do
    %{use: use?, check_every: every} = settings()
    c = counters()

    "Creature index: #{if use?, do: "on", else: "off"}; check: " <>
      "#{if every > 0, do: "1 in #{every}", else: "off"}; checked #{:atomics.get(c, @checks)}, " <>
      "mismatches #{:atomics.get(c, @mismatches)} (since this node started)."
  end

  def run(["on"]), do: change(fn s -> %{s | use: true} end, "on")

  def run(["off"]),
    do: change(fn s -> %{s | use: false} end, "off (in_range/5 walks every creature)")

  def run(["check", "off"]), do: change(fn s -> %{s | check_every: 0} end, "check off")

  def run(["check", n]) do
    case Integer.parse(n) do
      {every, ""} when every >= 1 ->
        change(fn s -> %{s | check_every: every} end, "check 1 in #{every}")

      _ ->
        usage()
    end
  end

  def run(_), do: usage()

  defp change(fun, label) do
    s = fun.(settings())
    put_settings(s.use, s.check_every)
    "Creature index: #{label}."
  end

  defp usage,
    do:
      "Usage: /c creature index on|off | /c creature index check <n>|off | /c creature index status " <>
        "(on serves queries from the index; check 1 in n compares a sample with the full walk)"

  defp counters do
    case :persistent_term.get(@counters_key, nil) do
      nil ->
        ref = :atomics.new(3, signed: false)
        :persistent_term.put(@counters_key, ref)
        ref

      ref ->
        ref
    end
  end
end
