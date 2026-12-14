defmodule BezgelorWorld.BugReport.Bead do
  @moduledoc """
  A report as a bead for the `br` tracker (docs/design/bug-reports.md). Pure.

  The beads file (`.beads/issues.jsonl`) is committed to git, which may be public. So a bead
  never carries the character's name, the account, e-mail or IP addresses; it says "a Warrior,
  level 3" and the report number. Staff open the report number in the portal for the rest.
  The player's own words are kept (the `/c bug` intro tells the player the developers read them).

  Labels: `player-report`, `area-<area>`, `source-<chat|client_window|field_kit>`, `realm-<id>` (the
  server instance it was filed on, docs/design/instances.md), `instance-<label>` when that is this
  node's realm and it has a label (`instance-testing`), and `quest-<id>` or `challenge-<id>`
  when the report names one.
  The description's first line names the server too. The external reference `bugreport:<id>` links the bead to the report and
  lets the sync job find a bead it created before a crash.
  """

  alias BezgelorCore.Realm
  alias BezgelorDb.Schema.BugReport
  alias BezgelorWorld.BugReport.{Categories, Challenges}

  @issue_text %{
    "didnt_count" => "an objective did not count",
    "didnt_appear" => "the quest did not appear, or cannot be had",
    "cant_hand_in" => "cannot hand the quest in",
    "other" => "something else"
  }

  @doc "The external reference that ties a bead to report `id`."
  @spec external_ref(integer()) :: String.t()
  def external_ref(id), do: "bugreport:#{id}"

  @doc "The report id in an external reference, or nil."
  @spec report_id(String.t() | nil) :: integer() | nil
  def report_id("bugreport:" <> id) do
    case Integer.parse(id) do
      {n, ""} -> n
      _ -> nil
    end
  end

  def report_id(_), do: nil

  @doc "The bead for a report: `%{title, description, labels, priority, external_ref, type}`."
  @spec build(BugReport.t()) :: map()
  def build(%BugReport{} = r) do
    %{
      title: title(r),
      description: description(r),
      labels: labels(r),
      priority: 2,
      type: "bug",
      external_ref: external_ref(r.id)
    }
  end

  @doc "The labels of a report's bead."
  def labels(%BugReport{} = r) do
    ["player-report", "area-#{r.area}", "source-#{String.replace(r.source, "_", "-")}"] ++
      realm_labels(r) ++ subject_labels(r)
  end

  defp subject_labels(%{context: %{"challenge" => %{"id" => id}}}), do: ["challenge-#{id}"]
  defp subject_labels(%{quest_id: id}) when is_integer(id), do: ["quest-#{id}"]
  defp subject_labels(_), do: []

  defp realm_labels(r) do
    realm_id = BugReport.realm_id(r)
    label = if realm_id == Realm.id(), do: Realm.label()

    ["realm-#{realm_id}" | if(label, do: ["instance-#{label}"], else: [])]
  end

  @doc "Which server a report was filed on, for people: `Testing (realm 2)`, or `Realm 1`."
  @spec realm_text(BugReport.t()) :: String.t()
  def realm_text(%BugReport{} = r) do
    realm_id = BugReport.realm_id(r)

    case Realm.describe(realm_id) do
      "Realm " <> _ = text -> text
      text -> "#{text} (realm #{realm_id})"
    end
  end

  @doc "The bead title: what and where, in one line."
  def title(%BugReport{} = r) do
    what =
      cond do
        r.area == "challenge" ->
          subject =
            Challenges.label(get_in(r.context, ["challenge"])) || Categories.area_label(r.area)

          name = get_in(r.context, ["character", "name"]) || r.character_name
          "#{subject}: #{first_words(scrub(r.description, name), 60)}"

        title = get_in(r.context, ["quest", "title"]) -> "Quest #{title}: #{issue(r)}"
        r.area == "combat" and ability(r) != nil -> "Ability #{ability(r)}: #{first_words(r.description, 60)}"
        true -> "#{Categories.area_label(r.area)}: #{first_words(r.description, 70)}"
      end

    String.slice("[report #{r.id}] " <> what, 0, 200)
  end

  defp issue(%{issue: nil, description: d}), do: first_words(d, 60)
  defp issue(%{issue: i}), do: Map.get(@issue_text, i, i)

  defp ability(%{ability_id: nil}), do: nil
  defp ability(%{ability_id: id, context: ctx}) do
    ctx |> Map.get("recent_casts", []) |> Enum.find_value(fn c -> c["ability_id"] == id && c["ability"] end)
  end

  defp first_words(text, max) do
    text = text |> to_string() |> String.replace(~r/\s+/, " ") |> String.trim()
    if String.length(text) > max, do: String.slice(text, 0, max - 1) <> "…", else: text
  end

  @doc "The bead body: a readable summary of the report and its context."
  @spec description(BugReport.t()) :: String.t()
  def description(%BugReport{context: ctx} = r) do
    ctx = ctx || %{}
    name = get_in(ctx, ["character", "name"]) || r.character_name

    [
      "Player report ##{r.id} (#{r.source}, #{DateTime.to_iso8601(r.inserted_at)}) on #{realm_text(r)}.",
      "Area: #{Categories.area_label(r.area)}" <> if(r.issue, do: ". Problem: #{Map.get(@issue_text, r.issue, r.issue)}.", else: "."),
      client_category(r),
      "",
      "Player wrote:",
      quote_text(scrub(r.description, name)),
      "",
      "Who and where: " <> who(ctx),
      quest(ctx),
      challenge(ctx),
      target(ctx),
      casts(ctx),
      server(ctx),
      events(ctx, name),
      log(ctx, name),
      "",
      "Full context (events, log lines, positions): staff portal /admin/bug-reports/#{r.id}. Not stored in this file: names and accounts."
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
  end

  defp client_category(%{subcategory_id: nil}), do: nil

  defp client_category(%{subcategory_id: id}) do
    case Categories.subcategory(id) do
      nil -> "Client window subcategory #{id}."
      s -> "Client window: #{s.category} / #{s.name}."
    end
  end

  defp quote_text(""), do: "> (no text)"
  defp quote_text(text), do: text |> String.split("\n") |> Enum.map_join("\n", &("> " <> &1))

  defp who(ctx) do
    c = ctx["character"] || %{}
    w = ctx["world"] || %{}
    pos = ctx["position"]

    [
      "#{c["class_name"] || "class #{c["class"]}"} level #{c["level"]}",
      "world #{w["world_name"] || w["world_id"]} (#{w["world_id"]}), zone #{zone(w)}, instance #{w["instance_id"]}",
      if(pos, do: "at #{Enum.join(pos, ", ")}")
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("; ")
  end

  defp zone(%{"zone_name" => name, "zone_id" => id}) when is_binary(name), do: "#{name} (#{id})"
  defp zone(w), do: w["zone_id"]

  defp quest(%{"quest" => %{} = q}) do
    objectives =
      for o <- q["objectives"] || [] do
        "  - objective #{o["id"]} (type #{o["type"]}) #{o["text"] || ""}: #{o["progress"]}/#{o["max"]}#{if o["done"], do: " done", else: ""}"
      end

    Enum.join(["Quest: #{q["title"]} (id #{q["id"]}), state #{q["state"]}"] ++ objectives, "\n")
  end

  defp quest(_), do: nil

  defp challenge(%{"challenge" => %{} = c}),
    do: "Challenge: #{Challenges.label(c)}, #{Challenges.summary(c)}"

  defp challenge(_), do: nil

  # The player targeted at submission is only visible to staff in the portal.
  defp target(%{"target" => %{"kind" => "player"}}), do: nil

  defp target(%{"target" => %{} = t}),
    do: "Target: #{t["name"] || "unknown"} (creature #{t["creature_id"]}, level #{t["level"]}, health #{t["health"]}/#{t["max_health"]})"

  defp target(_), do: nil

  defp casts(%{"recent_casts" => [_ | _] = casts}) do
    "Recent casts: " <>
      Enum.map_join(Enum.take(casts, 6), ", ", fn c -> "#{c["ability"] || c["ability_id"]} (#{c["ago_s"]} s ago)" end)
  end

  defp casts(_), do: nil

  defp server(%{"server" => %{} = s}),
    do: "Client build #{s["client_build"]}; server #{s["version"]}#{if s["commit"], do: " (" <> s["commit"] <> ")", else: ""}"

  defp server(_), do: nil

  defp events(%{"events" => [_ | _] = events}, name) do
    "Events in the 60 s before (#{length(events)}): " <>
      (events |> Enum.take(-12) |> Enum.map_join(", ", & &1["type"]) |> scrub(name))
  end

  defp events(_, _), do: nil

  defp log(%{"log" => [_ | _] = lines}, name) do
    important = Enum.filter(lines, &(&1["level"] in ["warning", "error", "critical"]))
    shown = (if important == [], do: Enum.take(lines, -5), else: Enum.take(important, -8))

    "Server log in the 60 s before (#{length(lines)} lines, #{length(important)} warnings or errors):\n" <>
      Enum.map_join(shown, "\n", fn l -> "  [#{l["level"]}] " <> scrub(l["text"], name) end)
  end

  defp log(_, _), do: nil

  # The character's own name out of free text and log lines.
  defp scrub(text, name) when is_binary(name) and byte_size(name) > 2,
    do: String.replace(to_string(text), name, "<player>")

  defp scrub(text, _), do: to_string(text)
end
