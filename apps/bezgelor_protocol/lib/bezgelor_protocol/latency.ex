defmodule BezgelorProtocol.Latency do
  @moduledoc """
  The round trips a client reports over its connection (`ClientStatisticsConnection`,
  `BezgelorProtocol.Handler.StatisticsConnectionHandler`): a histogram of the reported
  average RTTs, so a session of any length costs no more memory than the number of
  distinct values it saw (issue #2498).

  The connection keeps its histogram in `session_data[:latency]`; when the character
  leaves the world it becomes one `connection_latency` row
  (`BezgelorProtocol.Latency.Flush`, `BezgelorDb.ConnectionLatency`) with the exact p50
  and p95 (`percentile/2`, nearest rank) and the player's network prefix
  (`ip_prefix/1`), never the address itself.

  This module is pure: the histogram, its percentiles and the prefix. The live table
  `/c latency` reads is `BezgelorProtocol.Latency.Table`.
  """

  @max_rtt_ms 60_000

  @typedoc "A histogram: each reported RTT and how many times it was seen."
  @type histogram :: %{optional(pos_integer()) => pos_integer()}

  @type t :: %__MODULE__{
          hist: histogram(),
          n: non_neg_integer(),
          max: non_neg_integer(),
          started_at: DateTime.t() | nil
        }

  defstruct hist: %{}, n: 0, max: 0, started_at: nil

  @doc "A histogram with no samples."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc "The longest round trip a sample may be, in milliseconds."
  @spec max_rtt_ms() :: pos_integer()
  def max_rtt_ms, do: @max_rtt_ms

  @doc """
  Add one reported round trip. 0 is ignored (the client has not measured yet) and so is
  anything over `max_rtt_ms/0`, which is not a round trip at all.
  """
  @spec add(t(), integer() | nil) :: t()
  def add(%__MODULE__{} = latency, rtt_ms)
      when is_integer(rtt_ms) and rtt_ms > 0 and rtt_ms <= @max_rtt_ms do
    %__MODULE__{
      latency
      | hist: Map.update(latency.hist, rtt_ms, 1, &(&1 + 1)),
        n: latency.n + 1,
        max: max(latency.max, rtt_ms),
        started_at: latency.started_at || DateTime.utc_now()
    }
  end

  def add(latency, _rtt_ms), do: latency

  @doc """
  The value at `p` (0.5, 0.95: any float in 0..1) by nearest rank: the smallest sample
  whose rank reaches `ceil(p * n)`, so a hundred samples from 1 to 100 give 50 and 95.
  nil for an empty histogram.
  """
  @spec percentile(t(), float()) :: non_neg_integer() | nil
  def percentile(%__MODULE__{n: 0}, _p), do: nil

  def percentile(%__MODULE__{n: n, hist: hist}, p) do
    target = ceil(p * n)

    hist
    |> Enum.sort()
    |> Enum.reduce_while(0, fn {rtt_ms, count}, seen ->
      seen = seen + count
      if seen >= target, do: {:halt, rtt_ms}, else: {:cont, seen}
    end)
  end

  @doc "What to show and store about a histogram: counts and the two percentiles, or nil when empty."
  @spec summary(t() | nil) ::
          %{
            samples: non_neg_integer(),
            p50: non_neg_integer(),
            p95: non_neg_integer(),
            max: non_neg_integer()
          }
          | nil
  def summary(nil), do: nil
  def summary(%__MODULE__{n: 0}), do: nil

  def summary(%__MODULE__{} = latency) do
    %{
      samples: latency.n,
      p50: percentile(latency, 0.5),
      p95: percentile(latency, 0.95),
      max: latency.max
    }
  end

  @doc """
  The network a player connected from, and never the address: an IPv4 address's first three
  octets (`"192.168.4.0/24"`), an IPv6 address's first 48 bits (`"2001:db8:1234::/48"`), and
  an IPv4-mapped IPv6 address as the IPv4 address it is. nil for anything else.
  """
  @spec ip_prefix(term()) :: String.t() | nil
  def ip_prefix({a, b, c, d})
      when a in 0..255 and b in 0..255 and c in 0..255 and d in 0..255,
      do: "#{a}.#{b}.#{c}.0/24"

  def ip_prefix({0, 0, 0, 0, 0, 0xFFFF, ab, cd} = address) do
    if ipv6_address?(address), do: mapped_v4(ab, cd)
  end

  def ip_prefix({a, b, c, _d, _e, _f, _g, _h} = address) do
    if ipv6_address?(address),
      do: "#{hex(a)}:#{hex(b)}:#{hex(c)}::/48"
  end

  def ip_prefix(_other), do: nil

  defp ipv6_address?(address) do
    address |> Tuple.to_list() |> Enum.all?(&(is_integer(&1) and &1 in 0..0xFFFF))
  end

  # An IPv4-mapped address (::ffff:a.b.c.d) is the IPv4 address behind it.
  defp mapped_v4(high, low) do
    a = Bitwise.bsr(high, 8)
    b = Bitwise.band(high, 0xFF)
    c = Bitwise.bsr(low, 8)
    "#{a}.#{b}.#{c}.0/24"
  end

  defp hex(group), do: Integer.to_string(group, 16) |> String.downcase()
end

defmodule BezgelorProtocol.Latency.Table do
  @moduledoc """
  The live round trips of every connection, for `/c latency` (#2498) and for tests: a public
  named ETS table of `{connection_pid, row}` so the command reads every row without calling
  into other connections' processes. A row is `%{account_id, character_id, character_name,
  latency}`.

  Owned by this little process, started with the application, so the table lives as long as
  the server does; each connection writes its own row (in the statistics handler) and deletes
  it when it leaves the world or ends. A missing table degrades to a no-op, as the connection
  cleanup that calls it must never crash.
  """

  use GenServer

  @table :bezgelor_connection_latency

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    if :ets.whereis(@table) == :undefined do
      :ets.new(@table, [
        :named_table,
        :public,
        :set,
        read_concurrency: true,
        write_concurrency: true
      ])
    end

    {:ok, %{}}
  end

  @doc "Write a connection's row (only that connection does)."
  @spec put(pid(), map()) :: :ok
  def put(pid, row) when is_pid(pid) and is_map(row),
    do: safely(fn -> :ets.insert(@table, {pid, row}) end)

  @doc "Delete a connection's row (it left the world, or ended)."
  @spec delete(pid()) :: :ok
  def delete(pid) when is_pid(pid), do: safely(fn -> :ets.delete(@table, pid) end)

  @doc "A connection's row, as a list of none or one."
  @spec lookup(pid()) :: [map()]
  def lookup(pid) when is_pid(pid) do
    case safely(fn -> :ets.lookup(@table, pid) end) do
      [_ | _] = rows -> Enum.map(rows, &elem(&1, 1))
      _ -> []
    end
  end

  @doc "Every connection's row."
  @spec rows() :: [map()]
  def rows do
    case safely(fn -> :ets.tab2list(@table) end) do
      [_ | _] = rows -> Enum.map(rows, &elem(&1, 1))
      _ -> []
    end
  end

  @doc "Forget every row (a test's or a restart's clean slate)."
  @spec clear() :: :ok
  def clear, do: safely(fn -> :ets.delete_all_objects(@table) end)

  defp safely(fun) do
    fun.()
  rescue
    ArgumentError -> :ok
  end
end
