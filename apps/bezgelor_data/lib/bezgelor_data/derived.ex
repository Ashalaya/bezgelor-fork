defmodule BezgelorData.Derived do
  @moduledoc """
  Values worked out from the loaded data and kept until the data is loaded again.

  `BezgelorData.Store` owns the table: it calls `loading/0` before it replaces its tables and `loaded/0`
  after, which drops every kept value. Each entry carries the load it was worked out under, so a value
  worked out while a load was under way, or one that lands after it, is never served. A caller may also give
  a `version` (the checksum of the code that works the value out, so a hot code load drops it too).

  Only for values that depend on nothing but the loaded data and the code. With no table (this module hot
  loaded into a node whose Store started without it) nothing is kept and every value is worked out.
  """

  @table :bezgelor_data_derived

  @doc false
  def new do
    :ets.new(@table, [:set, :public, :named_table, read_concurrency: true])
    :ets.insert(@table, {:load, 0})
  end

  @doc false
  # The load number is odd while the data is being replaced.
  def loading, do: if(table?(), do: :ets.update_counter(@table, :load, 1))

  @doc false
  def loaded do
    if table?() do
      :ets.update_counter(@table, :load, 1)
      :ets.match_delete(@table, {:_, :_, :_, :_})
    end
  end

  @doc "The value kept under `key`, or `fun.()`, which is then kept (unless the data is being loaded)."
  @spec memo(term(), term(), (-> value)) :: value when value: term()
  def memo(key, version, fun), do: if(table?(), do: kept(key, version, fun), else: fun.())

  defp kept(key, version, fun) do
    load = load()

    case :ets.lookup(@table, key) do
      [{^key, ^load, ^version, value}] ->
        value

      _ ->
        value = fun.()

        if rem(load, 2) == 0 and load() == load,
          do: :ets.insert(@table, {key, load, version, value})

        value
    end
  end

  @doc """
  Which load of the data is in place: `{table, load}`, or `nil` while a load is under way or with
  no table. A new table (the Store restarted) gives a new value even though its count starts again.
  For values kept elsewhere that must change when the data does (`BezgelorWorld.Zone.SpawnDefs`).
  """
  @spec generation() :: {:ets.tid(), non_neg_integer()} | nil
  def generation do
    case :ets.whereis(@table) do
      :undefined ->
        nil

      table ->
        case :ets.lookup(table, :load) do
          [{:load, load}] when rem(load, 2) == 0 -> {table, load}
          _ -> nil
        end
    end
  end

  @doc "How many values are kept and the bytes of the table they are in."
  @spec info() :: %{entries: non_neg_integer(), bytes: non_neg_integer()}
  def info do
    %{
      entries: :ets.info(@table, :size) - 1,
      bytes: :ets.info(@table, :memory) * :erlang.system_info(:wordsize)
    }
  end

  defp table?, do: :ets.whereis(@table) != :undefined

  defp load, do: :ets.lookup_element(@table, :load, 2)
end
