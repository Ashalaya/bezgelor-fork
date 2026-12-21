defmodule BezgelorDb.Authorization.SyncTest do
  @moduledoc """
  The seeds write the permission registry and the role rules (docs/design/roles-and-permissions.md):
  running `Release.seed/0` twice changes nothing the second time, and a database seeded before roles
  were rules gains the new roles and its old roles' rules, keeping who holds which role.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  import Ecto.Query
  import ExUnit.CaptureIO

  alias BezgelorDb.{Accounts, Authorization, Release, Repo}
  alias BezgelorDb.Authorization.{Registry, Rules, Sync}
  alias BezgelorDb.Schema.{Permission, Role, RolePermission}

  defp seed, do: capture_io(fn -> Release.seed() end)

  defp role_keys(name) do
    name
    |> Authorization.get_role_by_name()
    |> Map.fetch!(:permissions)
    |> Enum.map(& &1.key)
    |> Enum.sort()
  end

  defp snapshot do
    roles =
      Repo.all(
        from(r in Role, order_by: r.name, select: {r.name, r.description, r.protected, r.rule})
      )

    perms =
      Repo.all(from(p in Permission, order_by: p.key, select: {p.key, p.category, p.description}))

    links =
      Repo.all(from(rp in RolePermission, select: {rp.role_id, rp.permission_id})) |> Enum.sort()

    {roles, perms, links}
  end

  test "Release.seed/0 writes every role's rule and effective permissions, and running it twice is idempotent" do
    seed()
    first = snapshot()

    for %{name: name, rule: rule} <- Rules.builtin() do
      role = Authorization.get_role_by_name(name)
      assert role.protected
      assert role.rule == rule
      assert role_keys(name) == Enum.sort(Rules.effective(rule)), name
    end

    assert length(Registry.all()) == Repo.aggregate(Permission, :count)

    seed()
    assert snapshot() == first
    assert {{0, 0}, _} = Sync.run()
  end

  test "an old database gains the new roles and rules, keeps its role holders and its custom roles" do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    # As the old seeds left it: categories by area, roles as lists, no rules, no Game Master.
    old_perms =
      for {key, category} <- [
            {"characters.teleport", "character_management"},
            {"users.view", "user_management"},
            {"chat.mute", "chat"},
            {"account.signature", "account_features"}
          ],
          into: %{} do
        p =
          Repo.insert!(%Permission{
            key: key,
            category: category,
            description: "old",
            inserted_at: now,
            updated_at: now
          })

        {key, p.id}
      end

    old_role = fn name, keys ->
      role =
        Repo.insert!(%Role{
          name: name,
          description: "old",
          protected: true,
          inserted_at: now,
          updated_at: now
        })

      Repo.insert_all(
        RolePermission,
        for(k <- keys, do: %{role_id: role.id, permission_id: old_perms[k]})
      )

      role
    end

    old_role.("Player", ["account.signature"])
    old_role.("Moderator", ["users.view", "chat.mute"])
    admin = old_role.("Admin", ["characters.teleport", "users.view"])
    old_role.("Super Admin", Map.keys(old_perms))

    custom =
      Repo.insert!(%Role{
        name: "Event host",
        description: "hand-picked",
        inserted_at: now,
        updated_at: now
      })

    Repo.insert_all(RolePermission, [
      %{role_id: custom.id, permission_id: old_perms["characters.teleport"]}
    ])

    {:ok, account} =
      Accounts.create_account("old#{System.unique_integer([:positive])}@test.local", "password")

    {:ok, _} = Authorization.assign_role(account, admin)

    seed()

    names = Repo.all(from(r in Role, select: r.name))
    for %{name: name} <- Rules.builtin(), do: assert(name in names)

    assert role_keys("Game Master") ==
             Enum.sort(Rules.effective(Rules.builtin_rule("Game Master")))

    assert role_keys("Admin") == Enum.sort(Rules.effective(Rules.builtin_rule("Admin")))
    assert Repo.get_by!(Permission, key: "characters.teleport").category == "characters"

    # The account still holds Admin, which now carries the rule's permissions.
    assert Authorization.has_permission?(account, "economy.grant_currency")
    assert Authorization.has_permission?(account, "characters.teleport")

    # A role made by hand keeps its list until someone edits it.
    assert Repo.get!(Role, custom.id).rule == nil
    assert role_keys("Event host") == ["characters.teleport"]
  end

  test "apply_rules/1 updates a custom rule role when its rule changes, touching only what differs" do
    seed()
    {:ok, role} = Authorization.create_role(%{name: "Helpers", rule: %{"tiers" => ["assist"]}})
    Sync.apply_rules([role])
    assert "characters.teleport" in role_keys("Helpers")
    refute "users.view" in role_keys("Helpers")

    {:ok, role} =
      Authorization.update_role(role, %{
        rule: %{
          "tiers" => ["assist"],
          "include" => ["users.view"],
          "exclude" => ["characters.teleport"]
        }
      })

    Sync.apply_rules([role])
    assert "users.view" in role_keys("Helpers")
    refute "characters.teleport" in role_keys("Helpers")
  end

  test "roles/0 survives a second writer creating a built-in role between its read and its insert" do
    # The boot task and a seed run both call roles/0; when both read no row for a name, the slower
    # insert must update the row the other one wrote, not fail on roles_name_index.
    %{name: name, description: description, rule: rule} = hd(Rules.builtin())
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.insert!(%Role{
      name: name,
      description: "written by the other writer",
      protected: false,
      rule: nil,
      inserted_at: now,
      updated_at: now
    })

    Sync.put_role(nil, name, %{description: description, protected: true, rule: rule}, now)

    assert [role] = Repo.all(from(r in Role, where: r.name == ^name))
    assert {role.description, role.protected, role.rule} == {description, true, rule}
  end
end
