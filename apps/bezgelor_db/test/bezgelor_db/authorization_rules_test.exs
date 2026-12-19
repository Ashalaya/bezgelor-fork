defmodule BezgelorDb.Authorization.RulesTest do
  @moduledoc """
  Role rules over the permission registry (docs/design/roles-and-permissions.md): a role's
  effective set, include and exclude, restricted keys, and a new permission picked up without
  touching any role.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorDb.Authorization.{Registry, Rules}

  defp effective(name), do: Rules.effective(Rules.builtin_rule(name))

  test "every permission declares a known domain and tier, and the keys are unique" do
    for p <- Registry.all() do
      assert p.domain in Registry.domains(), p.key
      assert p.tier in Registry.tiers(), p.key
      assert p.restricted in [nil, :super_admin, :entitlement, :tester, :bots], p.key
      assert p.description != "", p.key
    end

    assert Registry.keys() == Enum.uniq(Registry.keys())
  end

  test "running bots is no staff power, and no tier gives it; the bots page is an admin's" do
    assert effective("Bot User") == ["bots.run"]
    assert Enum.sort(effective("Bot Companions")) == ["bots.companions", "bots.run"]
    refute "bots.run" in Registry.staff_keys()
    refute "bots.companions" in Registry.staff_keys()
    assert "bots.manage" in effective("Admin")
    refute "bots.manage" in effective("Senior GM")
  end

  test "the built-in roles: each gets what its rule says" do
    player = effective("Player")
    moderator = effective("Moderator")
    gm = effective("Game Master")
    senior = effective("Senior GM")
    admin = effective("Admin")
    super_admin = effective("Super Admin")

    assert player == ["account.signature"]

    # Moderator: read everywhere, plus the social domain at every tier.
    for p <- Registry.all(), p.restricted == nil do
      assert p.key in moderator == (p.tier == "read" or p.domain == "social"), p.key
    end

    assert "chat.mute" in moderator and "users.ban" in moderator
    refute "characters.teleport" in moderator

    # Game Master: read, assist and character everywhere.
    assert "characters.teleport" in gm and "characters.modify_level" in gm and
             "quests.modify" in gm

    refute "economy.grant_currency" in gm
    refute "events.manage" in gm

    # Senior GM: and economy and world.
    assert "economy.grant_currency" in senior and "events.manage" in senior
    refute "server.set_log_levels" in senior

    # Admin: every tier but no restricted key; Super Admin: everything.
    assert "server.set_log_levels" in admin and "users.ban" in admin
    for p <- Registry.all(), p.restricted != nil, do: refute(p.key in admin, p.key)
    assert super_admin == Registry.keys()

    # Each role is a superset of the one below it.
    for {low, high} <- [{gm, senior}, {senior, admin}, {admin, super_admin}, {moderator, admin}] do
      assert low -- high == []
    end
  end

  test "erasing a player's chat log is a Senior GM power, not a Game Master's" do
    refute "chat.delete_logs" in effective("Game Master")

    for role <- ["Moderator", "Senior GM", "Admin", "Super Admin"] do
      assert "chat.delete_logs" in effective(role), role
    end
  end

  test "the Tester role holds only the tester tools, and they do not make an account staff" do
    assert effective("Tester") == ["tester.tools"]
    assert Registry.get("tester.tools").restricted == :tester
    refute "tester.tools" in Registry.staff_keys()
    refute "account.signature" in Registry.staff_keys()
    assert "quests.modify" in Registry.staff_keys()

    # No tier or domain rule reaches it: only Super Admin's "all" and the Tester role's include.
    for name <- ["Player", "Moderator", "Game Master", "Senior GM", "Admin"],
        do: refute("tester.tools" in effective(name), name)

    assert "tester.tools" in effective("Super Admin")
  end

  test "include adds keys, restricted ones included; exclude takes keys away and beats everything" do
    rule = %{
      "tiers" => ["read"],
      "include" => ["characters.teleport", "roles.create"],
      "exclude" => ["users.view"]
    }

    keys = Rules.effective(rule)

    assert "characters.teleport" in keys
    assert "roles.create" in keys
    assert "characters.view" in keys
    refute "users.view" in keys
    refute "characters.modify_level" in keys

    assert Rules.effective(%{"all" => true, "exclude" => ["roles.delete"]}) ==
             Registry.keys() -- ["roles.delete"]

    refute "users.view" in Rules.effective(%{
             "include" => ["users.view"],
             "exclude" => ["users.view"]
           })
  end

  test "a new permission is picked up by every role whose rule matches it" do
    new = %{
      key: "weather.set",
      domain: "world",
      tier: "world",
      description: "Change the weather",
      restricted: nil
    }

    permissions = Registry.all() ++ [new]

    assert "weather.set" in Rules.effective(Rules.builtin_rule("Senior GM"), permissions)
    assert "weather.set" in Rules.effective(Rules.builtin_rule("Admin"), permissions)
    assert "weather.set" in Rules.effective(Rules.builtin_rule("Super Admin"), permissions)
    refute "weather.set" in Rules.effective(Rules.builtin_rule("Game Master"), permissions)
    refute "weather.set" in Rules.effective(Rules.builtin_rule("Moderator"), permissions)

    # A domain rule picks it up too; a restricted one only through "all" or include.
    assert "weather.set" in Rules.effective(%{"domains" => ["world"]}, permissions)
    locked = %{new | restricted: :super_admin}
    refute "weather.set" in Rules.effective(%{"domains" => ["world"]}, Registry.all() ++ [locked])
    assert "weather.set" in Rules.effective(%{"all" => true}, Registry.all() ++ [locked])
  end

  test "normalize keeps the known fields, drops unknown tiers and domains and empty parts" do
    assert Rules.normalize(%{
             tiers: ["read", "nope", "read"],
             domains: ["social"],
             include: [],
             other: 1
           }) ==
             %{"tiers" => ["read"], "domains" => ["social"]}

    assert Rules.normalize(nil) == %{}
    assert Rules.effective(nil) == []

    assert Rules.describe(%{"tiers" => ["read"], "domains" => ["social"]}) ==
             "tiers read; domains social"

    assert Rules.describe(%{"all" => true}) == "everything"
    assert Rules.describe(%{}) == "nothing"
  end
end
