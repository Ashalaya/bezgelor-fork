defmodule BezgelorCore.Realm do
  @moduledoc """
  The realm this node serves: one server instance (production, testing), with its own database and
  its own row in the realm list (docs/design/instances.md). In code an instance is a "realm"
  (`realms` row, `realm_id`); "instance" already means a zone or dungeon instance.

  Every place that needs the realm id, name or instance settings reads them here, so one node can
  be configured as any realm. A source-scan test (`BezgelorCore.RealmLiteralTest`) fails when a
  literal realm id 1 appears in library code instead of a call to `id/0`.

  Configuration:

      config :bezgelor_realm, realm_id: 2, realm_name: "Bezgelor", label_in_name: true
      config :bezgelor_world, :instance, name: "testing", default_roles: [:tester]

  Releases read `REALM_ID`, `REALM_NAME`, `REALM_LABEL_IN_NAME` (`0` shows the bare name),
  `INSTANCE_NAME` and `INSTANCE_DEFAULT_ROLES` (comma separated role names) in `config/runtime.exs`. The literal default id below is the only one the
  library code may hold.
  """

  # The realm a node serves when nothing is configured (the development server).
  @default_id 1
  @default_name "Bezgelor"

  @doc "The id of the realm this node serves (`realms.id`, `characters.realm_id`, packet identities)."
  @spec id() :: pos_integer()
  def id, do: Application.get_env(:bezgelor_realm, :realm_id, @default_id)

  @doc "The realm's configured name (`REALM_NAME`), without the instance label."
  @spec name() :: String.t()
  def name, do: Application.get_env(:bezgelor_realm, :realm_name, @default_name)

  @doc """
  The instance label (`"production"`, `"testing"`), lowercase, or nil when none is configured (a
  development server).
  """
  @spec label() :: String.t() | nil
  def label do
    case instance()[:name] do
      nil -> nil
      name -> name |> to_string() |> String.trim() |> String.downcase() |> blank_nil()
    end
  end

  @doc """
  The name shown in the realm list and at login: the configured name, then a dash and the instance
  label, unless the instance is production, has no label, or the name already says
  it (`"Bezgelor - Testing"`). With `label_in_name: false` (`REALM_LABEL_IN_NAME=0`) the name is
  shown bare ("Arboria"); the label still governs the instance's behaviour.
  """
  @spec display_name() :: String.t()
  def display_name do
    if Application.get_env(:bezgelor_realm, :label_in_name, true),
      do: display_name(name(), label()),
      else: name()
  end

  @doc false
  @spec display_name(String.t(), String.t() | nil) :: String.t()
  def display_name(name, label) when label in [nil, "production"], do: name

  def display_name(name, label) do
    if String.contains?(String.downcase(name), label),
      do: name,
      else: "#{name} - #{String.capitalize(label)}"
  end

  @doc """
  How a player or staff member reads which server something concerns: the label, capitalised
  (`"Testing"`), or `"Realm <id>"` without one. `realm_id` defaults to this node's.
  """
  @spec describe(integer() | nil) :: String.t()
  def describe(realm_id \\ nil) do
    realm_id = realm_id || id()

    case {realm_id == id(), label()} do
      {true, label} when is_binary(label) -> String.capitalize(label)
      _ -> "Realm #{realm_id}"
    end
  end

  @doc """
  The roles every account holds on this instance without a stored assignment (role names, as in
  the `roles` table): `["Tester"]` on the testing instance, none on production. Atoms and
  lowercase names are accepted in the configuration (`:tester` is `"Tester"`).
  """
  @spec default_roles() :: [String.t()]
  def default_roles do
    instance()
    |> Keyword.get(:default_roles, [])
    |> parse_roles()
  end

  @doc """
  Role names from configuration: a list of atoms or strings, or a comma-separated string (the
  `INSTANCE_DEFAULT_ROLES` environment variable). Each name is trimmed and capitalised word by word.
  """
  @spec parse_roles(term()) :: [String.t()]
  def parse_roles(nil), do: []
  def parse_roles(roles) when is_binary(roles), do: roles |> String.split(",") |> parse_roles()

  def parse_roles(roles) when is_list(roles) do
    roles
    |> Enum.map(&(&1 |> to_string() |> String.trim()))
    |> Enum.reject(&(&1 == ""))
    |> Enum.map(&role_name/1)
    |> Enum.uniq()
  end

  def parse_roles(_), do: []

  # `tester` and `game_master` read as "Tester" and "Game Master"; a name with capitals is kept as
  # written. Roles are looked up ignoring case (`BezgelorDb.Authorization`), so this is cosmetic.
  defp role_name(name) do
    name = String.replace(name, "_", " ")

    if name == String.downcase(name),
      do: name |> String.split(" ", trim: true) |> Enum.map_join(" ", &String.capitalize/1),
      else: name
  end

  @doc """
  Whether this instance is a disposable test world (`INSTANCE_DISPOSABLE=1`, Arboria): its database
  is wiped at will, every account holds Tester there by default, and `BezgelorWorld.TestWorldGuard`
  refuses to start it as live or on live's database.
  """
  @spec disposable?() :: boolean()
  def disposable?, do: instance()[:disposable] == true

  @doc "The instance settings (`config :bezgelor_world, :instance`), a keyword list."
  @spec instance() :: keyword()
  def instance do
    case Application.get_env(:bezgelor_world, :instance) do
      list when is_list(list) -> list
      map when is_map(map) -> Map.to_list(map)
      _ -> []
    end
  end

  defp blank_nil(""), do: nil
  defp blank_nil(s), do: s
end
