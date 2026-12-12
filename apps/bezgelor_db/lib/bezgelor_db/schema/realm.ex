defmodule BezgelorDb.Schema.Realm do
  @moduledoc """
  Database schema for game realms (servers).

  ## Overview

  Realms represent game world servers that players can connect to.
  Each realm has a unique name and connection details.

  ## Fields

  - `name` - Unique realm display name
  - `address` - World server IP address
  - `port` - World server port
  - `type` - Realm type (:pve or :pvp)
  - `flags` - Realm flags bitfield
  - `online` - Whether the realm is currently online
  - `note_text_id` - Server message text ID
  - `required_permission` - A permission key an account must hold for this realm to select or
    enter it (`BezgelorDb.Realms.entry_allowed?/2`); the row is still listed for everyone. Nil
    (the default) admits everyone

  ## Example

      {:ok, realm} = Realms.create_realm(%{
        name: "Nexus",
        address: "127.0.0.1",
        port: 24000,
        type: :pve,
        online: true
      })
  """

  use Ecto.Schema
  import Ecto.Changeset

  @type realm_type :: :pve | :pvp

  @type t :: %__MODULE__{
          id: integer() | nil,
          name: String.t() | nil,
          address: String.t() | nil,
          port: integer() | nil,
          type: realm_type() | nil,
          flags: integer(),
          online: boolean(),
          note_text_id: integer(),
          required_permission: String.t() | nil,
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  schema "realms" do
    field :name, :string
    field :address, :string
    field :port, :integer
    field :type, Ecto.Enum, values: [:pve, :pvp]
    field :flags, :integer, default: 0
    field :online, :boolean, default: false
    field :note_text_id, :integer, default: 0
    field :required_permission, :string

    timestamps(type: :utc_datetime)
  end

  @doc """
  Build a changeset for creating or updating a realm.

  ## Validations

  - Name is required and must be unique
  - Address is required (IP address string)
  - Port is required and must be valid (1-65535)
  - Type is required
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(realm, attrs) do
    realm
    |> cast(attrs, [
      :name,
      :address,
      :port,
      :type,
      :flags,
      :online,
      :note_text_id,
      :required_permission
    ])
    |> validate_required([:name, :address, :port, :type])
    |> validate_number(:port, greater_than: 0, less_than: 65536)
    # A typo here would lock everyone out of the realm, so only a declared key is taken.
    |> validate_change(:required_permission, fn :required_permission, key ->
      if BezgelorDb.Authorization.Registry.declared?(key),
        do: [],
        else: [required_permission: "is not a declared permission"]
    end)
    |> unique_constraint(:name)
  end
end
