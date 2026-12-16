defmodule BezgelorWorld.Telemetry.Abuse do
  @moduledoc """
  Gross abuse detectors on the event stream (F12; fine-grained abuse
  management is #86 and is not built here).

  A `:telemetry` handler on six stream events counts them per key into
  one-minute buckets (an `:ets.update_counter/4` in the emitting process).
  `BezgelorWorld.Telemetry.Alerts` asks `firing/0` every check (10 s); a
  detector whose window count is over its threshold is an F9 alert (log,
  `alert.raised` stream event with the key as the actor, banner, the
  portal's Abuse page) until the count falls back.

  | Rule | Counts | Key | Window | Default threshold |
  |---|---|---|---|---|
  | `:abuse_login_account` | `session.login` + `session.login_failed` | account (or the email hash of an unknown one) | 5 min | 10 |
  | `:abuse_login_ip` | `session.login` + `session.login_failed` | IP hash | 5 min | 20 |
  | `:abuse_connection_flood` | `session.connected` (auth, realm, world) | IP hash | 1 min | 30 |
  | `:abuse_character_churn` | `character.created` + `character.deleted` | account | 60 min | 10 |
  | `:abuse_mail_volume` | `mail.sent` by a player | character | 10 min | 30 |
  | `:abuse_chat_volume` | `chat.message` | character | 1 min | 60 |

  Thresholds and windows: `config :bezgelor_world, :abuse, login_account:
  {10, 5}, ...` (`{threshold, minutes}`). The bases are in the designed-values
  register ("Event stream"). The detectors only raise alerts: nothing is
  blocked automatically.
  """

  use GenServer

  alias Bezgelor.Events.{Ip, Taxonomy}

  require Logger

  @table :bezgelor_abuse
  @handler "bezgelor-abuse-detectors"

  @defaults [
    login_account: {10, 5},
    login_ip: {20, 5},
    connection_flood: {30, 1},
    character_churn: {10, 60},
    mail_volume: {30, 10},
    chat_volume: {60, 1}
  ]

  @rules %{
    login_account: {:abuse_login_account, "logins for account", :account_id},
    login_ip: {:abuse_login_ip, "logins from IP hash", :ip_hash},
    connection_flood: {:abuse_connection_flood, "connections from IP hash", :ip_hash},
    character_churn: {:abuse_character_churn, "characters created/deleted by account", :account_id},
    mail_volume: {:abuse_mail_volume, "mails sent by character", :character_id},
    chat_volume: {:abuse_chat_volume, "chat lines by character", :character_id}
  }

  @events [
    :session_login,
    :session_login_failed,
    :session_connected,
    :character_created,
    :character_deleted,
    :mail_sent,
    :chat_message
  ]

  # -- API ----------------------------------------------------------------------------

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Thresholds and windows (`{threshold, minutes}` per detector)."
  @spec settings() :: keyword()
  def settings, do: Keyword.merge(@defaults, Application.get_env(:bezgelor_world, :abuse, []))

  @doc "The detectors' alerts firing now (in `BezgelorWorld.Telemetry.Alerts` form)."
  @spec firing() :: [map()]
  def firing, do: evaluate(counts(), settings(), now_minute())

  @doc """
  The current window count per detector and key, highest first:
  `[%{detector, key, count, threshold, minutes}]` (the portal's Abuse page).
  """
  @spec top(pos_integer()) :: [map()]
  def top(limit \\ 20) do
    s = settings()
    now = now_minute()

    counts()
    |> window_totals(s, now)
    |> Enum.map(fn {{detector, key}, count} ->
      {threshold, minutes} = Keyword.fetch!(s, detector)
      %{detector: detector, key: key, count: count, threshold: threshold, minutes: minutes}
    end)
    |> Enum.sort_by(&(-&1.count / &1.threshold))
    |> Enum.take(limit)
  end

  @doc """
  Each detector's highest window count over all its keys and its threshold:
  `[{detector, value, threshold}]` (0 with no counts). The metrics exporter's
  view: it never carries a key (an account, character or IP hash).
  """
  @spec levels() :: [{atom(), number(), number()}]
  def levels do
    s = settings()
    totals = window_totals(counts(), s, now_minute())

    for {detector, {threshold, _minutes}} <- s, Map.has_key?(@rules, detector) do
      value = for({{^detector, _key}, n} <- totals, do: n) |> Enum.max(fn -> 0 end)
      {detector, value, threshold}
    end
  end

  @doc """
  The pure evaluation: bucket counts `[{{detector, key, minute}, n}]`,
  settings, the current minute (unix minutes) in; alerts out.
  """
  @spec evaluate([{tuple(), integer()}], keyword(), integer()) :: [map()]
  def evaluate(counts, settings, now_minute) do
    for {{detector, key}, total} <- window_totals(counts, settings, now_minute),
        {threshold, minutes} = Keyword.fetch!(settings, detector),
        total > threshold do
      {rule, what, key_kind} = Map.fetch!(@rules, detector)

      %{
        id: {rule, key},
        rule: rule,
        severity: :warning,
        message: "abuse: #{total} #{what} #{format_key(key)} in #{minutes} min exceeds #{threshold}",
        value: total,
        threshold: threshold,
        subject: %{key_kind => key}
      }
    end
  end

  defp window_totals(counts, settings, now_minute) do
    Enum.reduce(counts, %{}, fn {{detector, key, minute}, n}, acc ->
      case Keyword.fetch(settings, detector) do
        {:ok, {_threshold, minutes}} when minute > now_minute - minutes ->
          Map.update(acc, {detector, key}, n, &(&1 + n))

        _ ->
          acc
      end
    end)
  end

  defp format_key(key) when is_binary(key), do: String.slice(key, 0, 12)
  defp format_key(key), do: to_string(key)

  @doc "Forget every count (tests)."
  @spec reset() :: :ok
  def reset do
    :ets.delete_all_objects(@table)
    :ok
  rescue
    ArgumentError -> :ok
  end

  defp counts do
    :ets.tab2list(@table)
  rescue
    ArgumentError -> []
  end

  defp now_minute, do: div(System.os_time(:second), 60)

  # -- the stream handler (runs in the emitting process) --------------------------------

  @doc false
  def handle_event(event, _measurements, meta, by_event) do
    case Map.get(by_event, event) do
      nil -> :ok
      name -> count(name, meta)
    end
  end

  defp count(name, meta) when name in [:session_login, :session_login_failed] do
    account = meta[:account_id] || meta[:email_hash]
    if account, do: bump(:login_account, account)
    if hash = ip_hash(meta), do: bump(:login_ip, hash)
  end

  defp count(:session_connected, meta), do: if(hash = ip_hash(meta), do: bump(:connection_flood, hash))

  defp count(name, %{account_id: account}) when name in [:character_created, :character_deleted] and not is_nil(account),
    do: bump(:character_churn, account)

  defp count(:mail_sent, %{character_id: cid} = meta) when is_integer(cid) do
    if meta[:kind] in [nil, :player, "player"], do: bump(:mail_volume, cid)
  end

  defp count(:chat_message, %{character_id: cid}) when is_integer(cid), do: bump(:chat_volume, cid)
  defp count(_, _), do: :ok

  defp ip_hash(%{ip_hash: h}) when is_binary(h), do: h
  defp ip_hash(%{ip: ip}) when not is_nil(ip), do: Ip.hash(ip)
  defp ip_hash(_), do: nil

  defp bump(detector, key) do
    k = {detector, key, now_minute()}
    :ets.update_counter(@table, k, 1, {k, 0})
  rescue
    ArgumentError -> :ok
  end

  # -- server -------------------------------------------------------------------------

  @impl true
  def init(_opts) do
    if :ets.whereis(@table) == :undefined,
      do: :ets.new(@table, [:set, :public, :named_table, write_concurrency: true])

    by_event = Map.new(@events, &{Taxonomy.telemetry_event(&1), &1})
    :telemetry.detach(@handler)
    :telemetry.attach_many(@handler, Map.keys(by_event), &__MODULE__.handle_event/4, by_event)
    Logger.metadata(service: :abuse)
    Process.send_after(self(), :prune, 60_000)
    {:ok, %{}}
  end

  @impl true
  def terminate(_reason, _state) do
    :telemetry.detach(@handler)
    :ok
  end

  @impl true
  def handle_info(:prune, state) do
    Process.send_after(self(), :prune, 60_000)
    longest = settings() |> Keyword.values() |> Enum.map(&elem(&1, 1)) |> Enum.max()
    cutoff = now_minute() - longest
    :ets.select_delete(@table, [{{{:_, :_, :"$1"}, :_}, [{:"=<", :"$1", cutoff}], [true]}])
    {:noreply, state}
  end

  def handle_info(_msg, state), do: {:noreply, state}
end
