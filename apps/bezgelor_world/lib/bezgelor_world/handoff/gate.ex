defmodule BezgelorWorld.Handoff.Gate do
  @moduledoc """
  The test world's gate (docs/design/test-world.md): on a node that takes live's players
  (`BezgelorProtocol.Handoff.client?/0`) the world port opens only while live speaks this
  build's contract.

    * **At start and every 5 minutes** it calls live's `hello`. When live lists this build's
      version and is another realm, it opens the world listener (if closed) and writes live's
      realm into this database's realm list (`BezgelorDb.Realms.upsert_realm/2`), so this
      world's Change Realm offers the way back. When live answers but refuses (wrong secret, this
      realm not trusted, the feature off) or speaks other versions, it closes the listener: live's
      realm monitor then sees the port closed and lists this realm offline, so nobody is sent
      into a world that would turn them away. When live does not answer, an open listener stays
      open (entry fails at world auth until live is back); a closed one stays closed and the
      check is retried every 15 seconds.
    * **Every 60 seconds** it asks live for the standing of the accounts in this world and
      disconnects the banned, suspended and deleted ones, and those live no longer admits to
      this realm (`not_permitted`: the realm's required permission was taken away). Their
      session key on this world is cleared too, so a key kept from the last entry cannot come
      back in without going through live again.

  `status/0` (and `/health`) says which state the gate is in.
  """

  use GenServer

  alias BezgelorDb.Realms
  alias BezgelorProtocol.{Handoff, TcpListener}
  alias BezgelorProtocol.Handoff.{Client, Entry}

  require Logger

  @recheck_ms 300_000
  @retry_ms 15_000
  @sweep_ms 60_000

  @doc """
  Options: `listener` (the world listener's `BezgelorProtocol.TcpListener` options, with its
  `:name`), `supervisor` (the DynamicSupervisor the listener runs under), and for tests `name`,
  `recheck_ms`, `retry_ms` and `sweep_ms`.
  """
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc "The gate's state: `:starting`, `:open`, or `{:closed, reason}`."
  @spec status(GenServer.server()) :: :starting | :open | {:closed, term()}
  def status(server \\ __MODULE__), do: GenServer.call(server, :status)

  @doc "Check live now (the result is in `status/1` when the call returns)."
  @spec check(GenServer.server()) :: :ok
  def check(server \\ __MODULE__), do: GenServer.call(server, :check, 15_000)

  @doc "Run the standing sweep now."
  @spec sweep(GenServer.server()) :: :ok
  def sweep(server \\ __MODULE__), do: GenServer.call(server, :sweep, 15_000)

  # --- Server ---------------------------------------------------------------------------------

  @impl true
  def init(opts) do
    Logger.metadata(service: :handoff_gate)

    state = %{
      listener: Keyword.fetch!(opts, :listener),
      supervisor: Keyword.fetch!(opts, :supervisor),
      status: :starting,
      recheck_ms: Keyword.get(opts, :recheck_ms, @recheck_ms),
      retry_ms: Keyword.get(opts, :retry_ms, @retry_ms),
      sweep_ms: Keyword.get(opts, :sweep_ms, @sweep_ms),
      timer: nil
    }

    send(self(), :check)
    Process.send_after(self(), :sweep, state.sweep_ms)
    {:ok, state}
  end

  @impl true
  def handle_call(:status, _from, state), do: {:reply, state.status, state}

  def handle_call(:check, _from, state) do
    state = run_check(state)
    {:reply, :ok, state}
  end

  def handle_call(:sweep, _from, state) do
    run_sweep(state)
    {:reply, :ok, state}
  end

  @impl true
  def handle_info(:check, state), do: {:noreply, run_check(state)}

  def handle_info(:sweep, state) do
    run_sweep(state)
    Process.send_after(self(), :sweep, state.sweep_ms)
    {:noreply, state}
  end

  def handle_info(_other, state), do: {:noreply, state}

  # --- hello -----------------------------------------------------------------------------------

  defp run_check(state) do
    if state.timer, do: Process.cancel_timer(state.timer)

    state =
      case hello() do
        {:ok, live} ->
          Handoff.put_home_realm(live)
          put_live_realm_row(live)
          open(state)

        {:incompatible, reason} ->
          Logger.error(
            "[Handoff] live refuses this world (#{inspect(reason)}): the world port stays closed"
          )

          Handoff.put_home_realm(nil)
          close(state, reason)

        {:unavailable, reason} ->
          case state.status do
            :open ->
              Logger.warning(
                "[Handoff] live did not answer hello (#{inspect(reason)}); the world port stays open"
              )

              state

            _ ->
              Logger.warning(
                "[Handoff] live did not answer hello (#{inspect(reason)}); the world port stays closed"
              )

              %{state | status: {:closed, {:unavailable, reason}}}
          end
      end

    delay = if state.status == :open, do: state.recheck_ms, else: state.retry_ms
    %{state | timer: Process.send_after(self(), :check, delay)}
  end

  defp hello do
    own = BezgelorCore.Realm.id()
    version = Handoff.version()

    case Client.hello() do
      {:ok, 200, %{"versions" => versions, "realm" => realm} = body} when is_list(versions) ->
        with true <- version in versions || {:incompatible, {:version, version, versions}},
             false <- same_database?(body["database"]) && {:incompatible, :same_database},
             {:ok, live} <- Entry.realm_struct(realm) |> bad_realm(),
             true <- live.id != own || {:incompatible, {:same_realm_id, own}} do
          {:ok, Map.take(live, [:id, :name, :address, :port, :flags, :type])}
        end

      {:ok, status, _} when status in [401, 404] ->
        # 401: wrong secret or this realm is not trusted; 404: the handoff is off on live.
        {:incompatible, {:refused, status}}

      {:ok, status, _} ->
        {:unavailable, {:status, status}}

      {:error, reason} ->
        {:unavailable, reason}
    end
  end

  @doc """
  Whether live's database fingerprint (from `hello`) is this node's own: the test world is
  connected to live's database and must not open. Nil (an older live) is never the same.
  """
  @spec same_database?(String.t() | nil) :: boolean()
  def same_database?(fingerprint) when is_binary(fingerprint) do
    fingerprint == BezgelorDb.DatabaseIdentity.fingerprint()
  rescue
    _ -> false
  end

  def same_database?(_), do: false

  defp bad_realm({:ok, _} = ok), do: ok
  defp bad_realm(_), do: {:incompatible, :bad_realm}

  # This world's Change Realm lists live: its row in this database, with live's id.
  defp put_live_realm_row(live) do
    attrs = live |> Map.take([:name, :address, :port, :flags, :type]) |> Map.put(:online, true)

    case Realms.upsert_realm(live.id, attrs) do
      {:ok, _} ->
        :ok

      {:error, changeset} ->
        Logger.warning("[Handoff] live's realm row: #{inspect(changeset.errors)}")
    end
  rescue
    error -> Logger.warning("[Handoff] live's realm row: #{Exception.message(error)}")
  end

  # --- The world listener -------------------------------------------------------------------

  defp open(%{status: :open} = state), do: state

  defp open(state) do
    case DynamicSupervisor.start_child(state.supervisor, TcpListener.child_spec(state.listener)) do
      {:ok, _} ->
        Logger.info(
          "[Handoff] live speaks contract v#{Handoff.version()}: the world port is open"
        )

        %{state | status: :open}

      {:error, {:already_started, _}} ->
        %{state | status: :open}

      {:error, reason} ->
        Logger.error("[Handoff] could not open the world port: #{inspect(reason)}")
        %{state | status: {:closed, {:listener, reason}}}
    end
  end

  defp close(state, reason) do
    for {_, pid, _, _} <- DynamicSupervisor.which_children(state.supervisor), is_pid(pid) do
      DynamicSupervisor.terminate_child(state.supervisor, pid)
    end

    %{state | status: {:closed, reason}}
  end

  # --- Standing sweep -------------------------------------------------------------------------

  defp run_sweep(%{status: :open}) do
    case BezgelorWorld.WorldManager.list_sessions() |> Enum.map(&elem(&1, 0)) |> Enum.take(500) do
      [] ->
        :ok

      ids ->
        case Client.standing(ids) do
          {:ok, 200, %{"standing" => standing}} when is_map(standing) ->
            for {id, s} <- standing, s in ["banned", "suspended", "deleted", "not_permitted"] do
              Logger.info("[Handoff] account #{id} is #{s} on live: disconnected")
              id = String.to_integer(id)
              forget_session_key(id)
              BezgelorWorld.Portal.kick_player(id, kick_reason(s))
            end

            :ok

          other ->
            Logger.warning("[Handoff] standing sweep: #{inspect(other, limit: 5)}")
        end
    end
  catch
    kind, reason ->
      Logger.warning("[Handoff] standing sweep failed: #{inspect({kind, reason}, limit: 5)}")
  end

  defp run_sweep(_state), do: :ok

  # This world's copy of the key the account entered with: without it, coming back needs a new
  # key from live, which live's redeem checks again.
  defp forget_session_key(account_id) do
    case BezgelorDb.Accounts.get_by_id(account_id) do
      nil -> :ok
      account -> BezgelorDb.Accounts.clear_session_key(account)
    end
  end

  defp kick_reason("banned"), do: "Your account has been banned"
  defp kick_reason("not_permitted"), do: "Your account may no longer enter this realm"
  defp kick_reason("suspended"), do: "Your account has been suspended"
  defp kick_reason(_), do: "Your account is no longer available"
end
