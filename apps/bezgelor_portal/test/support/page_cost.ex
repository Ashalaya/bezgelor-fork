defmodule BezgelorPortalWeb.PageCost do
  @moduledoc """
  Counts what a staff page costs: the zone sweeps it makes (calls into a stand-in zone instance) and the
  database queries it runs.
  """

  @doc """
  Register a stand-in zone instance that answers `:info` and reports each such call to the caller as
  `:zone_called`. It stops with the test.
  """
  def fake_zone(zone_id, name, players \\ 0) do
    test = self()
    info = %{zone_id: zone_id, instance_id: 1, zone_name: name, player_count: players, creature_count: 7}

    pid =
      spawn(fn ->
        {:ok, _} = Registry.register(BezgelorWorld.ZoneRegistry, {zone_id, 1}, nil)
        monitor = Process.monitor(test)
        send(test, :zone_ready)
        answer(test, info, monitor)
      end)

    receive do
      :zone_ready -> pid
    end
  end

  defp answer(test, info, monitor) do
    receive do
      {:"$gen_call", from, :info} ->
        send(test, :zone_called)
        GenServer.reply(from, info)
        answer(test, info, monitor)

      {:DOWN, ^monitor, _, _, _} ->
        :ok
    end
  end

  @doc "How many `:zone_called` messages are waiting (and take them)."
  def zone_calls(n \\ 0) do
    receive do
      :zone_called -> zone_calls(n + 1)
    after
      0 -> n
    end
  end

  @doc "Report every query run by `pid` to the caller as `{:query, source}`. Returns the handler id."
  def count_queries(pid) do
    id = "page-cost-#{System.unique_integer([:positive])}"
    :telemetry.attach(id, [:bezgelor_db, :repo, :query], &__MODULE__.query/4, {self(), pid})
    id
  end

  @doc false
  def query(_event, _measurements, metadata, {test, pid}) do
    if self() == pid, do: send(test, {:query, metadata[:source]})
  end

  @doc "The sources of the queries reported so far (and take them)."
  def queries(acc \\ []) do
    receive do
      {:query, source} -> queries([source | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
