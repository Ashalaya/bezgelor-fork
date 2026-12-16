defmodule BezgelorBots.Answers do
  @moduledoc """
  The answers to requests that change something for good (`create`, `delete`), by the owner, the session and the
  request's `ref`, for ten minutes: a program that asks again after a drop gets the first answer, not a second set of
  bots. After a new connection it names its earlier session in `hello` (`"session": "s-..."`).
  """

  use GenServer

  @table __MODULE__
  @keep_ms 600_000

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(_) do
    :ets.new(@table, [:named_table, :public, :set])
    Process.send_after(self(), :sweep, 60_000)
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, state) do
    :ets.select_delete(@table, [{{:_, :_, :"$1"}, [{:<, :"$1", now() - @keep_ms}], [true]}])
    Process.send_after(self(), :sweep, 60_000)
    {:noreply, state}
  end

  @doc "Claim a request: `:new` the first time, then `:pending` until its answer is known, then the answer."
  @spec claim(term()) :: :new | :pending | {:answer, map()}
  def claim(key) do
    if :ets.insert_new(@table, {key, :pending, now()}) do
      :new
    else
      case :ets.lookup(@table, key) do
        [{_, :pending, _}] -> :pending
        [{_, answer, _}] -> {:answer, answer}
        [] -> claim(key)
      end
    end
  end

  @spec put(term(), map()) :: true
  def put(key, answer), do: :ets.insert(@table, {key, answer, now()})

  @doc "The request came to nothing (its process crashed): it may be asked again."
  @spec forget(term()) :: true
  def forget(key), do: :ets.delete(@table, key)

  defp now, do: System.monotonic_time(:millisecond)
end
