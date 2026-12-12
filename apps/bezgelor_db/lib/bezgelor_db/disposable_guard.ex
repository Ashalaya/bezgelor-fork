defmodule BezgelorDb.DisposableGuard do
  @moduledoc """
  The test world's guard rails (docs/design/test-world.md, "Guard rails"), checked **before this
  node writes anything** to its database: as the first child after `BezgelorDb.Repo` in
  `BezgelorDb.Application` (so before `BezgelorDb.Authorization.Sync` rewrites role permissions),
  and at the start of `BezgelorDb.Release.migrate/0` and `seed/0`, which the release and start
  scripts run before the server. A test world (Arboria) is wiped at will and makes every account a
  Tester, so it must never run as live or on live's database.

  The node refuses when:

    * it is a handoff client (`HANDOFF_URL` set) but not marked disposable (`INSTANCE_DISPOSABLE=1`);
    * it is marked disposable and
      * is named production or has no instance name (`INSTANCE_NAME`),
      * runs the login or realm server (`START_AUTH`, `START_REALM`): that is live's job,
      * serves the handoff to test worlds (`HANDOFF_REALMS`): that is live,
      * or its database does not carry the disposable marker
        (`BezgelorDb.DatabaseIdentity.marked_disposable?/0`; live's database never does). A new
        test world's database is marked once, right after it is created and before the first
        migration (`BezgelorDb.Release.mark_disposable/0`).

  A node that is neither disposable nor a handoff client (live, any self-hosted server) is never
  probed: nothing changes for it. In test the check does nothing.
  """

  alias BezgelorCore.Realm

  @min_secret_bytes 32

  @doc """
  Runs the check from the configuration (or `facts:` and `env:` given); raises when the node must
  not go on. Returns `:ok`.
  """
  @spec enforce!(keyword()) :: :ok
  def enforce!(opts \\ []) do
    env = Keyword.get_lazy(opts, :env, &env/0)

    if env != :test do
      case check(Keyword.get_lazy(opts, :facts, &facts/0)) do
        :ok -> :ok
        {:error, msg} -> raise "refusing to start: " <> msg
      end
    end

    :ok
  end

  @doc false
  def child_spec(opts) do
    %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}, restart: :temporary}
  end

  @doc """
  As a supervisor child: runs `enforce!/1` and returns `:ignore`, or raises, which fails the
  supervisor's start, so no later child (Authorization.Sync) runs.
  """
  @spec start_link(keyword()) :: :ignore
  def start_link(opts \\ []) do
    enforce!(opts)
    :ignore
  end

  @doc "The node's facts, from the configuration of every app (loaded here if need be)."
  @spec facts() :: map()
  def facts do
    for app <- [:bezgelor_world, :bezgelor_realm, :bezgelor_auth, :bezgelor_protocol],
        do: Application.load(app)

    handoff = Application.get_env(:bezgelor_protocol, :handoff, []) |> List.wrap()
    secret = handoff[:secret]
    secret? = is_binary(secret) and byte_size(secret) >= @min_secret_bytes

    %{
      disposable: Realm.disposable?(),
      label: Realm.label(),
      handoff_client: secret? and is_binary(handoff[:url]) and handoff[:url] != "",
      handoff_serving: secret? and List.wrap(handoff[:realms]) != [],
      start_auth: Application.get_env(:bezgelor_auth, :start_server, true) == true,
      start_realm: Application.get_env(:bezgelor_realm, :start_server, true) == true,
      database_marked: &BezgelorDb.DatabaseIdentity.marked_disposable?/0,
      database: &BezgelorDb.DatabaseIdentity.name/0
    }
  end

  @doc """
  Decides from the node's facts: `:ok` or `{:error, message}`. `database_marked` and `database`
  are functions, called only for a disposable node.
  """
  @spec check(map()) :: :ok | {:error, String.t()}
  def check(%{disposable: false, handoff_client: true}) do
    {:error,
     "this node is a test world (HANDOFF_URL is set) but is not marked disposable. Set " <>
       "INSTANCE_DISPOSABLE=1 in its environment; a test world's database is wiped at will."}
  end

  def check(%{disposable: false}), do: :ok

  def check(%{disposable: true} = f) do
    cond do
      f.label in [nil, "production"] ->
        {:error,
         "INSTANCE_DISPOSABLE=1 on an instance named #{inspect(f.label || "production")}. A " <>
           "disposable test world has its own INSTANCE_NAME (for example arboria)."}

      f.start_auth or f.start_realm ->
        {:error,
         "INSTANCE_DISPOSABLE=1 on a node that runs the login or realm server: that is live. " <>
           "A test world sets START_AUTH=off and START_REALM=off."}

      f.handoff_serving ->
        {:error,
         "INSTANCE_DISPOSABLE=1 on a node that serves the handoff to test worlds " <>
           "(HANDOFF_REALMS): that is live."}

      not safely(f.database_marked, false) ->
        {:error,
         "INSTANCE_DISPOSABLE=1 but the database #{inspect(safely(f.database, "?"))} is not " <>
           "marked disposable: DATABASE_URL may name live's database. Point it at the test " <>
           "world's own database; for a newly created one, run " <>
           "BezgelorDb.Release.mark_disposable() once, before the first migration."}

      true ->
        :ok
    end
  end

  # An unreadable answer counts as the safe one (the marker as absent).
  defp safely(fun, fallback) do
    fun.()
  rescue
    _ -> fallback
  catch
    :exit, _ -> fallback
  end

  defp env do
    Application.load(:bezgelor_world)
    Application.get_env(:bezgelor_world, :config_env, :prod)
  end
end
