defmodule BezgelorWorld.InstanceGuard do
  @moduledoc """
  Boot check for the instance's default roles (docs/design/instances.md), the companion of
  `BezgelorWorld.GmGuard`.

  Default roles (`config :bezgelor_world, :instance, default_roles`, `INSTANCE_DEFAULT_ROLES`) are held
  by every account. Only an instance whose label is on the allow-list (`testing`, `staging`;
  `BezgelorDb.Authorization.DefaultRoles`) may give them anything beyond the account features: the
  Tester role's `tester.tools` or any staff key (`BezgelorDb.Authorization.Registry.staff_keys/0`). On
  any other label (`production`, none, or one nobody thought of: `prod`, `live`, a typo) the world
  server refuses to start when one of them does. A role that is not built in is looked up in the
  database; when it cannot be read, it counts as granting everything (the check fails closed). There
  is no escape hatch: a server that wants everyone to be a tester names itself `testing`
  (`INSTANCE_NAME=testing`). In dev the check logs one info line; in test it does nothing.

  The same rule holds after boot: a change to a default role's name, rule or permissions that would
  break it is refused (`BezgelorDb.Authorization.DefaultRoles.check_change/2`).
  """
  require Logger

  import Ecto.Query

  alias BezgelorCore.Realm
  alias BezgelorDb.Authorization.{DefaultRoles, Rules}

  @doc "Runs the check from the application config; raises when the server must not start."
  @spec enforce!() :: :ok
  def enforce! do
    env = Application.get_env(:bezgelor_world, :config_env, :prod)

    case check(env, Realm.label(), Realm.default_roles(), &role_keys/1, Realm.disposable?()) do
      :ok -> :ok
      {:info, msg} -> Logger.info(msg)
      {:error, msg} -> raise msg
    end

    :ok
  end

  @doc """
  Decides what the boot does for an environment, the instance label, the default roles and a
  function giving a role's permission keys (`:unknown` when it cannot be read).
  """
  @spec check(atom(), String.t() | nil, [String.t()], (String.t() -> [String.t()] | :unknown), boolean()) ::
          :ok | {:info, String.t()} | {:error, String.t()}
  def check(env, label, roles, keys, disposable \\ false) do
    case DefaultRoles.check(env, label, roles, keys, disposable) do
      {:error, msg} ->
        {:error,
         "refusing to start: #{msg} Remove them from INSTANCE_DEFAULT_ROLES (config :bezgelor_world, " <>
           ":instance, default_roles), or set INSTANCE_NAME=testing on a testing server."}

      other ->
        other
    end
  end

  @doc false
  @spec role_keys(String.t()) :: [String.t()] | :unknown
  def role_keys(name) do
    builtin =
      Enum.find(Rules.builtin(), &(String.downcase(&1.name) == String.downcase(name)))

    if builtin, do: Rules.effective(builtin.rule), else: stored_role_keys(name)
  end

  defp stored_role_keys(name) do
    BezgelorDb.Repo.all(
      from(r in BezgelorDb.Schema.Role,
        join: rp in BezgelorDb.Schema.RolePermission,
        on: rp.role_id == r.id,
        join: p in BezgelorDb.Schema.Permission,
        on: p.id == rp.permission_id,
        where: fragment("lower(?)", r.name) == ^String.downcase(name),
        select: p.key
      )
    )
  rescue
    _ -> :unknown
  catch
    :exit, _ -> :unknown
  end
end
