defmodule BezgelorWorld.BugReport.TriageTest do
  @moduledoc "Triage helper, pure parts: untriaged filter, duplicate grouping, guess index and matching."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorDb.Schema.BugReport
  alias BezgelorWorld.BugReport.Triage

  defp report(id, overrides) do
    struct(
      BugReport,
      Map.merge(
        %{
          id: id,
          area: "quest",
          source: "chat",
          description: "d",
          inserted_at: ~U[2026-10-12 21:00:00.000000Z],
          context: %{}
        },
        overrides
      )
    )
  end

  defp item(r, bead_id \\ nil), do: %{bead: %{"id" => bead_id || "bz-#{r.id}", "title" => "t#{r.id}"}, report: r}

  defp quest_ctx(stuck) do
    %{
      "quest" => %{
        "title" => "Hunting Nex",
        "objectives" => [
          %{"id" => 766, "done" => true},
          %{"id" => stuck, "done" => false}
        ]
      }
    }
  end

  test "untriaged: open and not confirmed or triaged" do
    assert Triage.untriaged?(%{"status" => "open", "labels" => ["player-report"]})
    refute Triage.untriaged?(%{"status" => "open", "labels" => ["confirmed"]})
    refute Triage.untriaged?(%{"status" => "open", "labels" => ["triaged"]})
    refute Triage.untriaged?(%{"status" => "in_progress", "labels" => []})
    refute Triage.untriaged?(%{"status" => "closed", "labels" => []})
  end

  test "same quest and same stuck objective group together; a different objective stays apart" do
    a = item(report(1, %{quest_id: 5, context: quest_ctx(767)}))
    b = item(report(2, %{quest_id: 5, context: quest_ctx(767)}))
    c = item(report(3, %{quest_id: 5, context: quest_ctx(768)}))
    groups = Triage.group([a, b, c])

    assert [%{key: {:quest, 5, 767}, items: [_, _]}, %{key: {:quest, 5, 768}, items: [_]}] = groups
  end

  test "ability, then creature, then single" do
    a = item(report(1, %{area: "combat", ability_id: 10}))
    b = item(report(2, %{area: "combat", ability_id: 10}))
    c = item(report(3, %{area: "npc", target_creature_id: 99}))
    d = item(report(4, %{area: "npc", target_creature_id: 99}))
    e = item(report(5, %{area: "other"}))

    keys = Triage.group([a, b, c, d, e]) |> Enum.map(&{&1.key, length(&1.items)})
    assert {{:ability, 10}, 2} in keys
    assert {{:creature, 99}, 2} in keys
    assert {{:report, 5}, 1} in keys
  end

  test "challenge reports group by selection, never by the incidental target" do
    attrs = %{area: "challenge", target_creature_id: 99}
    challenge = %{"id" => 71, "title" => "Pilfering Pearls", "active" => false}
    selected = Map.put(attrs, :context, %{"challenge" => challenge})
    a = report(1, selected)
    b = report(2, %{selected | target_creature_id: 100})
    c = report(3, put_in(selected, [:context, "challenge", "id"], 72))
    items = Enum.map([a, b, c, report(4, attrs), report(5, attrs)], &item/1)

    assert [%{key: {:challenge, 71}, items: [_, _]} | rest] = Triage.group(items)
    assert Enum.map(rest, & &1.key) == [{:challenge, 72}, {:report, 4}, {:report, 5}]
    assert "challenge 71" in Triage.terms(a)
    assert "Pilfering Pearls" in Triage.terms(a)

    text = Triage.render(items, [])
    assert text =~ "challenge 71 (2 reports)"
    assert text =~ "Pilfering Pearls (id 71), Inactive"
  end

  test "a bead without a report row is its own group" do
    assert Triage.key(%{report: nil, bead: %{"id" => "bz-x"}}) == {:bead, "bz-x"}
  end

  @delta """
  # Title

  ## Quests, paths and progression

  ### Quest spawns

  Guesses (2 of 9 records; reference 0, derived 7, guess 2):

  **designed_spawns.json** (`designed_spawns.json`):

  * `spawns[0]` Nex Scout: objective 767 has no marker: around the quest giver 16622: guess
  * `spawns[1]` Captain Thokov: objective 4869 has no marker: around the quest giver 16622: guess

  Another block.

  ### Chosen in code

  * Kill reputation (designed, to tune)
  * Datacube pickup range 40 units (designed, with a stated basis)
  * Never-activated path age -365 days (basis unknown)
  """

  test "the guess index keeps guess bullets and the 'to tune' / 'basis unknown' ones, with line numbers" do
    index = Triage.parse_delta(@delta)
    texts = Enum.map(index, & &1.text)

    assert Enum.any?(texts, &String.contains?(&1, "Nex Scout"))
    assert Enum.any?(texts, &String.contains?(&1, "Captain Thokov"))
    assert Enum.any?(texts, &String.contains?(&1, "Kill reputation"))
    assert Enum.any?(texts, &String.contains?(&1, "basis unknown"))
    refute Enum.any?(texts, &String.contains?(&1, "Datacube pickup"))
    assert Enum.find(index, &String.contains?(&1.text, "Nex Scout")).line == 11
  end

  @table_delta """
  # Title

  ## Quests, paths and progression

  ### Quest spawns

  Intro line.

  | Name | Records |
  |---|---:|
  | Not a guess table | 3 |

  <!-- guesses -->
  | Where | What | Basis |
  |---|---|---|
  | `spawns[0–1]` (2) | Nex Scout | objective 767 has no marker: around the quest giver 16622 (guess) |
  | `areas[3]` | - | Quest 8259: the \\[QT\\] text names a place with a \\| pipe (guess) |

  Text after the table.

  | Name | Records |
  |---|---:|
  | Also not a guess table | 4 |

  ### Quests: chosen in code

  <!-- guesses -->
  | Register area | Entry | Status |
  |---|---|---|
  | Loot | Kill reputation | designed, to tune |
  """

  test "the guess index reads the rows of the tables that follow the guesses marker" do
    index = Triage.parse_delta(@table_delta)
    texts = Enum.map(index, & &1.text)

    assert length(index) == 3
    assert "`spawns[0–1]` (2) Nex Scout: objective 767 has no marker: around the quest giver 16622 (guess)" in texts
    assert Enum.any?(texts, &(&1 =~ "`areas[3]`: Quest 8259: the [QT] text names a place with a | pipe"))
    assert Enum.any?(texts, &(&1 =~ "Loot Kill reputation: designed, to tune"))
    refute Enum.any?(texts, &(&1 =~ "Not a guess table" or &1 =~ "Also not"))
    assert Enum.find(index, &(&1.text =~ "Nex Scout")).line == 16
    assert Enum.find(index, &(&1.text =~ "Nex Scout")).section == "Quests, paths and progression"

    r = report(1, %{quest_id: 5, context: quest_ctx(767)})
    assert [%{term: "objective 767"}] = Triage.guesses_for(r, index)
  end

  test "a report touching a guess gets it as evidence, by objective id with whole-word matching" do
    index = Triage.parse_delta(@delta)
    r = report(1, %{quest_id: 5, context: quest_ctx(767)})

    assert [%{term: "objective 767", text: text}] = Triage.guesses_for(r, index)
    assert text =~ "Nex Scout"

    # objective 76 must not match 767
    r2 = report(2, %{quest_id: 5, context: quest_ctx(76)})
    assert Triage.guesses_for(r2, index) == []
  end

  test "terms: quest title, objective ids, target and ability names, ids" do
    r =
      report(1, %{
        quest_id: 3480,
        ability_id: 10,
        target_creature_id: 1234,
        context:
          Map.merge(quest_ctx(767), %{
            "target" => %{"name" => "Pump-Action Rolf"},
            "recent_casts" => [%{"ability_id" => 10, "ability" => "Rapid Strike"}]
          })
      })

    terms = Triage.terms(r)
    assert "Hunting Nex" in terms
    assert "objective 767" in terms
    assert "Pump-Action Rolf" in terms
    assert "Rapid Strike" in terms
    assert "quest 3480" in terms
    assert "creature 1234" in terms
  end

  test "render: groups, duplicate hint, guess evidence; nothing waiting says so" do
    index = Triage.parse_delta(@delta)
    r1 = report(1, %{quest_id: 5, description: "first", context: quest_ctx(767)})
    r2 = report(2, %{quest_id: 5, description: "second", context: quest_ctx(767)})
    text = Triage.render([item(r1), item(r2)], index)

    assert text =~ "2 untriaged player report(s) in 1 group(s)"
    assert text =~ "quest 5, stuck at objective 767 (2 reports) - likely the same problem"
    assert text =~ "wrote: \"first\""
    assert text =~ "GUESS"
    assert Triage.render([], index) == "No untriaged player reports."
  end

  test "the real delta document parses and has guesses" do
    path = Path.expand("../../../../docs/community/wildstar-delta.md", __DIR__)
    index = Triage.guess_index(path)
    assert length(index) > 100
    assert Triage.guess_index("/nonexistent") == []
  end
end
