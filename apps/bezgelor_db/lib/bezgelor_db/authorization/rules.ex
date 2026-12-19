defmodule BezgelorDb.Authorization.Rules do
  @moduledoc """
  Roles are rules, not lists (docs/design/roles-and-permissions.md). A rule is a map with string keys,
  stored on the role (`roles.rule`):

    * `"all"`: `true` grants every declared permission, restricted ones included (Super Admin)
    * `"tiers"`: the risk tiers granted in every domain
    * `"domains"`: the domains granted at every tier
    * `"include"`: keys granted whatever the tiers and domains say (the only way, short of `"all"`, to
      grant a restricted key)
    * `"exclude"`: keys taken away; an exclude beats everything else

  A permission matches when its tier is in `"tiers"` or its domain is in `"domains"`, unless it is
  restricted (`BezgelorDb.Authorization.Registry`). `effective/1` evaluates a rule against the
  registry, so a newly declared permission reaches every role whose rule matches it.

  `builtin/0` is the rule of each role the server seeds; `BezgelorDb.Authorization.Sync` writes them
  and every role's effective permissions to the database at seed and boot time.
  """

  alias BezgelorDb.Authorization.Registry

  @type t :: %{optional(String.t()) => boolean() | [String.t()]}

  @fields ~w(all tiers domains include exclude)

  @builtin [
    %{
      name: "Player",
      description: "Every account: no staff powers, the Signature tier account features",
      rule: %{"include" => ["account.signature"]}
    },
    %{
      name: "Tester",
      description:
        "The tester tools on your own character (quest setup, teleport to a quest, level, revive); not staff. Every account on the testing realm holds it",
      rule: %{"include" => ["tester.tools"]}
    },
    %{
      name: "PTR Tester",
      description:
        "May enter the test world (Arboria, the PTR) from live; nothing else, and nothing on live itself",
      rule: %{"include" => ["testing.enter"]}
    },
    %{
      name: "Bot User",
      description:
        "May create and run bots of their own over Bot Link, with keys made on the website; not staff",
      rule: %{"include" => ["bots.run"]}
    },
    %{
      name: "Bot Companions",
      description:
        "The server's own bot program: runs bots and supplies companions to players who ask for group fill",
      rule: %{"include" => ["bots.companions", "bots.run"]}
    },
    %{
      name: "Moderator",
      description:
        "Looks at everything; handles chat, mutes, kicks, bans and player reports (the social domain)",
      rule: %{"tiers" => ["read"], "domains" => ["social"]}
    },
    %{
      name: "Game Master",
      description:
        "Helps players and changes one character at a time: teleport, revive, levels, quests, titles",
      rule: %{"tiers" => ["read", "assist", "character"]}
    },
    %{
      name: "Senior GM",
      description:
        "A Game Master who can also create value (currency, items, the store), change the world and erase a player's chat log",
      rule: %{
        "tiers" => ["read", "assist", "character", "economy", "world"],
        "include" => ["chat.delete_logs"]
      }
    },
    %{
      name: "Admin",
      description:
        "Every tier, including accounts, bans and server settings; not role management",
      rule: %{"tiers" => ["read", "assist", "character", "economy", "world", "admin"]}
    },
    %{
      name: "Super Admin",
      description:
        "Everything, including role management and the server's most dangerous switches",
      rule: %{"all" => true}
    }
  ]

  @doc "The roles the server seeds: name, description and rule. They are protected."
  @spec builtin() :: [%{name: String.t(), description: String.t(), rule: t()}]
  def builtin, do: @builtin

  @doc "The rule of the built-in role `name`, or nil."
  @spec builtin_rule(String.t()) :: t() | nil
  def builtin_rule(name) do
    Enum.find_value(@builtin, fn role -> if role.name == name, do: role.rule end)
  end

  @doc """
  Put a rule in its stored form: string keys, only the known fields, sorted unique lists, unknown
  tiers and domains dropped. Keys in include and exclude are kept as given (a key that is not
  declared simply matches nothing).
  """
  @spec normalize(map() | nil) :: t()
  def normalize(nil), do: %{}

  def normalize(rule) when is_map(rule) do
    rule = Map.new(rule, fn {k, v} -> {to_string(k), v} end)

    for field <- @fields, Map.has_key?(rule, field), into: %{} do
      value = rule[field]

      case field do
        "all" -> {field, value == true}
        "tiers" -> {field, list(value) |> Enum.filter(&(&1 in Registry.tiers()))}
        "domains" -> {field, list(value) |> Enum.filter(&(&1 in Registry.domains()))}
        _ -> {field, list(value)}
      end
    end
    |> Enum.reject(fn {_, v} -> v in [false, []] end)
    |> Map.new()
  end

  defp list(value) when is_list(value),
    do: value |> Enum.map(&to_string/1) |> Enum.uniq() |> Enum.sort()

  defp list(_), do: []

  @doc """
  Whether the rule's tiers, domains or `all` (not its include or exclude lists) match `permission`.
  """
  @spec base_match?(t(), Registry.permission()) :: boolean()
  def base_match?(rule, permission) do
    rule = normalize(rule)

    cond do
      rule["all"] ->
        true

      permission.restricted != nil ->
        false

      true ->
        permission.tier in Map.get(rule, "tiers", []) or
          permission.domain in Map.get(rule, "domains", [])
    end
  end

  @doc """
  The rule's effective permission keys, in registry order. `permissions` defaults to the registry;
  tests pass their own list to show a new permission being picked up.
  """
  @spec effective(map() | nil, [Registry.permission()]) :: [String.t()]
  def effective(rule, permissions \\ Registry.all()) do
    rule = normalize(rule)
    include = MapSet.new(Map.get(rule, "include", []))
    exclude = MapSet.new(Map.get(rule, "exclude", []))

    for permission <- permissions,
        base_match?(rule, permission) or MapSet.member?(include, permission.key),
        not MapSet.member?(exclude, permission.key),
        do: permission.key
  end

  @doc "A short plain-English summary of a rule, for the portal and the docs."
  @spec describe(map() | nil) :: String.t()
  def describe(rule) do
    rule = normalize(rule)

    parts =
      cond do
        rule["all"] ->
          ["everything"]

        true ->
          tiers = Map.get(rule, "tiers", [])
          domains = Map.get(rule, "domains", [])

          [
            if(tiers != [], do: "tiers " <> Enum.join(tiers, ", ")),
            if(domains != [], do: "domains " <> Enum.join(domains, ", "))
          ]
      end

    parts =
      parts ++
        [
          if(rule["include"], do: "plus " <> Enum.join(rule["include"], ", ")),
          if(rule["exclude"], do: "except " <> Enum.join(rule["exclude"], ", "))
        ]

    case Enum.reject(parts, &is_nil/1) do
      [] -> "nothing"
      parts -> Enum.join(parts, "; ")
    end
  end
end
