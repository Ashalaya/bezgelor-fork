defmodule BezgelorDb.Authorization.DefaultRoles do
  @moduledoc """
  The rule for an instance's default roles (docs/design/instances.md): the roles every account holds
  on this realm (`config :bezgelor_world, :instance, default_roles`, `INSTANCE_DEFAULT_ROLES`).

  A default role may grant tester or staff permissions (the Tester role's `tester.tools`, entry to
  the test world `testing.enter`, or any key of `BezgelorDb.Authorization.Registry.staff_keys/0`) only on an instance whose label is on an
  allow-list, `testing` and `staging`, or on a disposable test world (`INSTANCE_DISPOSABLE=1`,
  Arboria, whatever its name; `BezgelorWorld.TestWorldGuard` refuses such a node when it looks like
  live). Any other label (`production`, none, or `prod`,
  `live`, a typo) is treated as production. The check is made twice:

    * at boot, by `BezgelorWorld.InstanceGuard`, which refuses to start;
    * when a role's name, rule or permissions change (`BezgelorDb.Authorization.create_role/1`,
      `update_role/2`, `set_role_permissions/2`), which refuses the change when the role is one of
      this instance's default roles, so a server that started clean cannot be given everyone-a-tester
      by an edit in the admin pages afterwards.

  In development a privileged default role is allowed with a log line; in tests the check is off
  (`config :bezgelor_world, :config_env`).
  """

  alias BezgelorCore.Realm
  alias BezgelorDb.Authorization.Registry

  # The labels on which default roles may grant tester or staff permissions. An allow-list, so a
  # label nobody thought of fails closed.
  @allowed_labels ~w(testing staging)

  @doc "The instance labels on which default roles may grant tester or staff permissions."
  @spec allowed_labels() :: [String.t()]
  def allowed_labels, do: @allowed_labels

  @doc """
  Decides for an environment, the instance label, the default roles and a function giving a role's
  permission keys (`:unknown` when they cannot be read, which counts as privileged).
  """
  @spec check(atom(), String.t() | nil, [String.t()], (String.t() -> [String.t()] | :unknown)) ::
          :ok | {:info, String.t()} | {:error, String.t()}
  def check(env, label, roles, keys), do: check(env, label, roles, keys, false)

  @doc """
  `check/4` for an instance that may be disposable (`BezgelorCore.Realm.disposable?/0`): a
  disposable test world may give default roles tester permissions whatever its name.
  """
  @spec check(atom(), String.t() | nil, [String.t()], (String.t() -> [String.t()] | :unknown), boolean()) ::
          :ok | {:info, String.t()} | {:error, String.t()}
  def check(:test, _label, _roles, _keys, _disposable), do: :ok
  def check(_env, label, _roles, _keys, _disposable) when label in @allowed_labels, do: :ok
  def check(_env, _label, _roles, _keys, true), do: :ok

  def check(env, label, roles, keys, false) do
    case Enum.filter(roles, &privileged?(keys.(&1))) do
      [] ->
        :ok

      bad when env == :dev ->
        {:info,
         "every account holds #{Enum.join(bad, ", ")} on this development server (default roles)"}

      bad ->
        {:error,
         "the default roles #{inspect(bad)} would give every account on #{describe(label)} " <>
           "tester or staff permissions. Default roles may grant them only on an instance named " <>
           "#{Enum.join(@allowed_labels, " or ")}."}
    end
  end

  @doc """
  The check for a change to the role `name` that would leave it with permission `keys`, on this
  node: `:ok`, `{:info, message}` (development) or `{:error, message}`. Roles that are not default
  roles here are always `:ok`.
  """
  @spec check_change(String.t() | nil, [String.t()]) ::
          :ok | {:info, String.t()} | {:error, String.t()}
  def check_change(name, keys) when is_binary(name) do
    defaults = Enum.map(Realm.default_roles(), &String.downcase/1)

    if String.downcase(name) in defaults,
      do: check(env(), Realm.label(), [name], fn _ -> keys end, Realm.disposable?()),
      else: :ok
  end

  def check_change(_name, _keys), do: :ok

  @doc "Whether permission keys go beyond the account features (`:unknown` does)."
  @spec privileged?([String.t()] | :unknown) :: boolean()
  def privileged?(:unknown), do: true

  def privileged?(keys) do
    privileged =
      MapSet.new([
        Registry.get("tester.tools").key,
        Registry.get("testing.enter").key | Registry.staff_keys()
      ])
    Enum.any?(keys, &MapSet.member?(privileged, &1))
  end

  defp env, do: Application.get_env(:bezgelor_world, :config_env, :prod)

  defp describe(nil), do: "this unnamed (production) server"
  defp describe("production"), do: "the production server"
  defp describe(label), do: "this server, named #{inspect(label)} (treated as production),"
end
