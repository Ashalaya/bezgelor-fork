defmodule BezgelorWorld.Telemetry.SysMonitor do
  @moduledoc """
  Names the garbage collections and scheduling stalls of the Erlang VM that take long.

  `BezgelorWorld.Zone.SlowMessages` says which message a zone took too long over; this says
  what the VM itself saw while it ran: a process whose garbage collection took
  `long_gc_ms` or more (a zone's collection of its large heap, or somebody else's), a process
  that held a scheduler for `long_schedule_ms` or more without yielding, a process whose heap
  grew past `large_heap_words`, and a distribution port that blocked its senders. One shared
  stall (a collection of a big heap, the host) shows as lines of several processes at the same
  second; one zone's own collection shows as that zone's line alone.

  It is the VM's `:erlang.system_monitor/2`, which only one process per node may hold: it is
  set when this process starts and given back to the previous holder (if any) when it ends. A
  line is written for each event (`[SysMon]`, a warning) and sent as telemetry
  `[:bezgelor, :sysmon, :long_gc | :long_schedule | :large_heap | :busy_dist_port]`, with the
  measurements `duration_ms` (the collection or the run), `heap_words` and the metadata `pid`,
  `name` (`"zone 51/1"`, a registered name, or the initial call) and `info`. The VM sends an
  event only past its threshold, so the cost while nothing is slow is nil.

      config :bezgelor_world, :sys_monitor,
        long_gc_ms: 100, long_schedule_ms: 100, large_heap_words: nil

  A threshold of `nil` or `0` turns that event off; `enabled: false` turns the monitor off.
  """

  use GenServer

  require Logger

  @defaults [enabled: true, long_gc_ms: 100, long_schedule_ms: 100, large_heap_words: nil]

  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @doc "The settings: `config :bezgelor_world, :sys_monitor` over the defaults."
  @spec settings(keyword()) :: keyword()
  def settings(overrides \\ []) do
    @defaults
    |> Keyword.merge(Application.get_env(:bezgelor_world, :sys_monitor, []))
    |> Keyword.merge(overrides)
  end

  @doc "The `:erlang.system_monitor/2` options for `settings`: only the events with a threshold."
  @spec monitor_options(keyword()) :: list()
  def monitor_options(settings) do
    for {key, tag} <- [
          long_gc_ms: :long_gc,
          long_schedule_ms: :long_schedule,
          large_heap_words: :large_heap
        ],
        (value = settings[key]) not in [nil, 0],
        do: {tag, value}
  end

  @impl true
  def init(opts) do
    settings = settings(Keyword.take(opts, Keyword.keys(@defaults)))

    case {settings[:enabled], monitor_options(settings)} do
      {true, [_ | _] = options} ->
        previous = :erlang.system_monitor(self(), [:busy_dist_port | options])
        {:ok, %{previous: previous}}

      _ ->
        {:ok, %{previous: :off}}
    end
  end

  @impl true
  def handle_info({:monitor, pid, event, info}, state)
      when event in [:long_gc, :long_schedule, :large_heap] do
    report(pid, event, info)
    {:noreply, state}
  end

  def handle_info({:monitor, pid, :busy_dist_port, port}, state) do
    report(pid, :busy_dist_port, port)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, %{previous: :off}), do: :ok

  def terminate(_reason, %{previous: previous}) do
    case previous do
      {pid, options} when is_pid(pid) -> :erlang.system_monitor(pid, options)
      _ -> :erlang.system_monitor(:undefined)
    end

    :ok
  end

  # What the VM told, as a line and as telemetry.
  defp report(pid, event, info) do
    name = describe(pid)
    {duration_ms, heap_words} = measure(event, info)

    Logger.warning(
      "[SysMon] #{event} #{name}: #{if duration_ms, do: "#{duration_ms} ms, "}heap #{heap_words || "?"} words"
    )

    :telemetry.execute(
      [:bezgelor, :sysmon, event],
      %{duration_ms: duration_ms || 0, heap_words: heap_words || 0},
      %{pid: pid, name: name, info: info}
    )
  end

  # A collection's time and the heap it left (young + old, in words); a run's time; a large heap's size.
  defp measure(:long_gc, info) when is_list(info) do
    {Keyword.get(info, :timeout) || Keyword.get(info, :time),
     (Keyword.get(info, :heap_size) || 0) + (Keyword.get(info, :old_heap_size) || 0)}
  end

  defp measure(:long_schedule, {_kind, info}) when is_list(info),
    do: {Keyword.get(info, :timeout), nil}

  defp measure(:long_schedule, info) when is_list(info), do: {Keyword.get(info, :timeout), nil}
  defp measure(:large_heap, info) when is_list(info), do: {nil, Keyword.get(info, :heap_size)}
  defp measure(_event, _info), do: {nil, nil}

  @doc """
  A name for a process in a log line: its zone (`"zone 51/1"`) when it is a zone instance, else
  its registered name, else its initial call, else the pid.
  """
  @spec describe(pid() | port()) :: String.t()
  def describe(pid) when is_pid(pid) do
    case zone(pid) do
      {zone_id, instance_id} ->
        "zone #{zone_id}/#{instance_id}"

      nil ->
        case Process.info(pid, [:registered_name, :initial_call]) do
          [registered_name: name, initial_call: _] when is_atom(name) and name != [] ->
            inspect(name)

          [registered_name: _, initial_call: call] ->
            inspect(call)

          nil ->
            inspect(pid)
        end
    end
  end

  def describe(other), do: inspect(other)

  defp zone(pid) do
    case Registry.keys(BezgelorWorld.ZoneRegistry, pid) do
      [{zone_id, instance_id} | _] -> {zone_id, instance_id}
      _ -> nil
    end
  rescue
    ArgumentError -> nil
  end
end
