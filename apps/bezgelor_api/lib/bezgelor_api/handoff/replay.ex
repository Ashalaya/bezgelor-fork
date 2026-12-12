defmodule BezgelorApi.Handoff.Replay do
  @moduledoc """
  Live refuses a signed handoff request it has already seen (`BezgelorApi.Handoff.Router`): each
  `POST`'s signature is remembered for twice the allowed clock skew, so a captured request
  cannot be sent again while its timestamp is still accepted. Started with the handoff listener;
  it owns the table and drops old entries every minute.
  """

  use GenServer

  @table :bezgelor_handoff_replay
  @keep_seconds 2 * 60 + 5
  @sweep_ms 60_000

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Records `signature`; `:ok` the first time, `{:error, :replayed}` after. Without the table
  (the listener is not running) every request is refused.
  """
  @spec first_use(String.t(), integer()) :: :ok | {:error, :replayed | :not_running}
  def first_use(signature, now \\ System.os_time(:second)) do
    if :ets.insert_new(@table, {signature, now + @keep_seconds}), do: :ok, else: {:error, :replayed}
  rescue
    ArgumentError -> {:error, :not_running}
  end

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: true])
    Process.send_after(self(), :sweep, @sweep_ms)
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, state) do
    now = System.os_time(:second)
    :ets.select_delete(@table, [{{:_, :"$1"}, [{:<, :"$1", now}], [true]}])
    Process.send_after(self(), :sweep, @sweep_ms)
    {:noreply, state}
  end
end
