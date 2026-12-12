defmodule BezgelorDb.Realms do
  @moduledoc """
  Realm management context.

  ## Overview

  This module provides the primary interface for realm operations:

  - Listing available realms
  - Creating and updating realms
  - Managing realm online status

  ## Usage

      # List all online realms
      realms = Realms.list_online_realms()

      # Get a specific realm
      realm = Realms.get_realm(1)

      # Set realm online
      {:ok, realm} = Realms.set_online(realm, true)
  """

  import Ecto.Query
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.Realm

  @doc """
  Get all realms.

  ## Returns

  List of all realm structs.
  """
  @spec list_realms() :: [Realm.t()]
  def list_realms do
    Repo.all(Realm)
  end

  @doc """
  Whether an account may select and enter `realm`: always for a row without a
  `required_permission`; otherwise only an account holding that permission for that realm
  (`BezgelorDb.Authorization.has_permission_on_realm?/3`: the PTR Tester role, assigned for every
  realm or for that one, or Super Admin). A nil account never passes a requirement. The row is
  listed for everyone either way (`RealmListHandler` shows it locked).
  """
  @spec entry_allowed?(Realm.t(), integer() | nil) :: boolean()
  def entry_allowed?(%Realm{required_permission: nil}, _account_id), do: true

  def entry_allowed?(%Realm{id: id, required_permission: key}, account_id) do
    BezgelorDb.Authorization.has_permission_on_realm?(account_id, key, id)
  end

  @doc """
  Get only online realms.

  ## Returns

  List of realms where `online` is true.
  """
  @spec list_online_realms() :: [Realm.t()]
  def list_online_realms do
    Realm
    |> where([r], r.online == true)
    |> Repo.all()
  end

  @doc """
  Get first online realm.

  Used for simple realm selection when client authenticates.

  ## Returns

  - First online `Realm` struct
  - `nil` if no realms are online
  """
  @spec get_first_online_realm() :: Realm.t() | nil
  def get_first_online_realm do
    Realm
    |> where([r], r.online == true)
    |> first()
    |> Repo.one()
  end

  @doc """
  Get a realm by ID.

  ## Parameters

  - `id` - The realm ID

  ## Returns

  - `Realm` struct if found
  - `nil` if not found
  """
  @spec get_realm(integer()) :: Realm.t() | nil
  def get_realm(id) do
    Repo.get(Realm, id)
  end

  @doc """
  Get a realm by name.

  ## Parameters

  - `name` - The realm name

  ## Returns

  - `Realm` struct if found
  - `nil` if not found
  """
  @spec get_realm_by_name(String.t()) :: Realm.t() | nil
  def get_realm_by_name(name) do
    Repo.get_by(Realm, name: name)
  end

  @doc """
  Create a new realm.

  ## Parameters

  - `attrs` - Map with realm attributes

  ## Returns

  - `{:ok, realm}` on success
  - `{:error, changeset}` on failure

  ## Example

      {:ok, realm} = Realms.create_realm(%{
        name: "Nexus",
        address: "127.0.0.1",
        port: 24000,
        type: :pve
      })
  """
  @spec create_realm(map()) :: {:ok, Realm.t()} | {:error, Ecto.Changeset.t()}
  def create_realm(attrs) do
    %Realm{}
    |> Realm.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Update an existing realm.

  ## Parameters

  - `realm` - The realm to update
  - `attrs` - Map with attributes to update

  ## Returns

  - `{:ok, realm}` on success
  - `{:error, changeset}` on failure
  """
  @spec update_realm(Realm.t(), map()) :: {:ok, Realm.t()} | {:error, Ecto.Changeset.t()}
  def update_realm(%Realm{} = realm, attrs) do
    realm
    |> Realm.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Create or update the realm row with id `id` (a realm id is fixed: the server it names runs
  with `REALM_ID` set to it). The id sequence is moved past it, so a realm created later never
  collides. Used for another server's row in this database's realm list: live's row for its
  test world (`BezgelorDb.Release.put_realm/2`) and the test world's row for live
  (`BezgelorWorld.Handoff.Gate`).
  """
  @spec upsert_realm(pos_integer(), map()) :: {:ok, Realm.t()} | {:error, Ecto.Changeset.t()}
  def upsert_realm(id, attrs) when is_integer(id) and id > 0 do
    result =
      (Repo.get(Realm, id) || %Realm{id: id})
      |> Realm.changeset(attrs)
      |> Repo.insert_or_update()

    with {:ok, _} <- result do
      Repo.query!("SELECT setval(pg_get_serial_sequence('realms', 'id'), GREATEST((SELECT max(id) FROM realms), 1))")
    end

    result
  end

  @doc """
  Delete a realm.

  ## Parameters

  - `realm` - The realm to delete

  ## Returns

  - `{:ok, realm}` on success
  - `{:error, changeset}` on failure
  """
  @spec delete_realm(Realm.t()) :: {:ok, Realm.t()} | {:error, Ecto.Changeset.t()}
  def delete_realm(%Realm{} = realm) do
    Repo.delete(realm)
  end

  @doc """
  Set a realm's online status.

  ## Parameters

  - `realm` - The realm to update
  - `online` - Boolean online status

  ## Returns

  - `{:ok, realm}` on success
  - `{:error, changeset}` on failure
  """
  @spec set_online(Realm.t(), boolean()) :: {:ok, Realm.t()} | {:error, Ecto.Changeset.t()}
  def set_online(%Realm{} = realm, online) do
    update_realm(realm, %{online: online})
  end

  @doc """
  Convert an IP address string to network byte order uint32.

  ## Parameters

  - `ip_string` - IP address as string (e.g., "127.0.0.1")

  ## Returns

  The IP as a uint32 in network byte order (big-endian).

  ## Example

      iex> Realms.ip_to_uint32("127.0.0.1")
      2130706433  # 0x7F000001
  """
  @spec ip_to_uint32(String.t()) :: non_neg_integer()
  def ip_to_uint32(ip_string) when is_binary(ip_string) do
    [a, b, c, d] =
      ip_string
      |> String.split(".")
      |> Enum.map(&String.to_integer/1)

    <<n::big-unsigned-32>> = <<a, b, c, d>>
    n
  end
end
