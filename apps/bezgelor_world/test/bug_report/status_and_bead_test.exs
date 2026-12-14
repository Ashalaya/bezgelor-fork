defmodule BezgelorWorld.BugReport.StatusAndBeadTest do
  @moduledoc "The pure parts of the sync: bead to report status, and the report as a bead (no names in it)."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorDb.Schema.BugReport
  alias BezgelorWorld.BugReport.{Bead, Replies, Status}

  describe "Status.from_bead/1" do
    test "open beads are filed, unless confirmed or in progress" do
      assert Status.from_bead(%{"status" => "open", "labels" => ["player-report"]}) == "filed"
      assert Status.from_bead(%{"status" => "open", "labels" => ["player-report", "confirmed"]}) == "confirmed"
      assert Status.from_bead(%{"status" => "in_progress", "labels" => []}) == "confirmed"
      assert Status.from_bead(%{"status" => "deferred", "labels" => []}) == "filed"
    end

    test "closed beads: duplicate, won't fix, fixed, or just closed" do
      closed = fn labels, reason -> %{"status" => "closed", "labels" => labels, "close_reason" => reason} end
      assert Status.from_bead(closed.(["duplicate"], nil)) == "duplicate"
      assert Status.from_bead(closed.([], "Duplicate of bz-abc")) == "duplicate"
      assert Status.from_bead(closed.(["wontfix"], "")) == "wont_fix"
      assert Status.from_bead(closed.([], "Won't fix: as designed")) == "wont_fix"
      assert Status.from_bead(closed.([], "Wontfix")) == "wont_fix"
      assert Status.from_bead(closed.(["fixed"], "")) == "fixed"
      assert Status.from_bead(closed.([], "Fixed: objective 5 counted twice")) == "fixed"
      assert Status.from_bead(closed.([], "Completed: tested in game")) == "fixed"
      assert Status.from_bead(closed.([], "Could not reproduce")) == "closed"
      assert Status.from_bead(closed.([], nil)) == "closed"
    end

    test "the reply note is the last 'Reply to player:' comment" do
      bead = %{
        "comments" => [
          %{"text" => "Reply to player: first version"},
          %{"text" => "internal: reproduced on dev"},
          %{"text" => "Reply to player:  It works now, thank you!\nSee you in game."}
        ]
      }

      assert Status.reply_note(bead) == "It works now, thank you!\nSee you in game."
      assert Status.reply_note(%{"comments" => [%{"text" => "nothing"}]}) == nil
      assert Status.reply_note(%{}) == nil
    end
  end

  describe "Bead" do
    defp report(overrides \\ %{}) do
      struct(
        BugReport,
        Map.merge(
          %{
            id: 12,
            account_id: 1,
            character_id: 9,
            character_name: "Gwynneth",
            source: "chat",
            area: "quest",
            issue: "didnt_count",
            quest_id: 3480,
            description: "Gwynneth killed five Nex and it says 0 of 10",
            inserted_at: ~U[2026-10-12 21:30:00.000000Z],
            context: %{
              "character" => %{"name" => "Gwynneth", "class_name" => "Warrior", "level" => 3},
              "world" => %{"world_id" => 426, "world_name" => "Northern Wilds", "zone_id" => 647, "instance_id" => 1},
              "position" => [1.0, 2.0, 3.0],
              "server" => %{"client_build" => 16_042, "version" => "0.1.0", "commit" => "abc123"},
              "quest" => %{
                "id" => 3480,
                "title" => "Hunting Nex",
                "state" => "accepted",
                "objectives" => [%{"id" => 767, "type" => 2, "text" => "Kill Nex", "progress" => 0, "max" => 10, "done" => false}]
              },
              "target" => %{"name" => "Nex Scout", "creature_id" => 55, "level" => 3, "health" => 100, "max_health" => 100},
              "recent_casts" => [%{"ability" => "Rapid Strike", "ago_s" => 3}],
              "events" => [%{"type" => "combat.kill"}],
              "log" => [
                %{"level" => "warning", "text" => "[Quest] Gwynneth objective 767 not advanced"},
                %{"level" => "info", "text" => "[Cast] fine"}
              ]
            }
          },
          overrides
        )
      )
    end

    test "labels, external reference and title" do
      bead = Bead.build(report())
      realm = "realm-#{BezgelorCore.Realm.id()}"
      assert bead.labels == ["player-report", "area-quest", "source-chat", realm, "quest-3480"]
      assert bead.external_ref == "bugreport:12"
      assert bead.title == "[report 12] Quest Hunting Nex: an objective did not count"
      assert Bead.report_id("bugreport:12") == 12
      assert Bead.report_id("gh-12") == nil
      assert Bead.report_id(nil) == nil
    end

    test "the client window report is labelled by its source" do
      assert "source-client-window" in Bead.labels(report(%{source: "client_window", quest_id: nil}))
    end

    test "a selected challenge is identified in the tracker and reply, with progress for staff" do
      challenge = %{
        "id" => 71,
        "title" => "Pilfering Pearls",
        "active" => true,
        "count" => 4,
        "goal" => 10,
        "tier" => 1,
        "remaining_ms" => 4200,
        "left_area" => true
      }

      r =
        report(%{
          source: "field_kit",
          area: "challenge",
          quest_id: nil,
          issue: nil,
          context: %{
            "challenge" => challenge,
            "target" => %{"kind" => "player", "name" => "Bystander"}
          },
          description: "Gwynneth collected more than four"
        })

      bead = Bead.build(r)
      assert "area-challenge" in bead.labels
      assert "challenge-71" in bead.labels
      assert bead.title =~ "Pilfering Pearls (id 71)"
      assert bead.description =~ "Pilfering Pearls (id 71)"
      assert bead.description =~ "progress 4/10, tier 1, 4200 ms left, outside the area"
      refute bead.title =~ "Gwynneth"
      refute bead.description =~ "Gwynneth"
      refute bead.description =~ "Bystander"

      {_, body} = Replies.text(r, "fixed")
      assert body =~ "Pilfering Pearls (id 71)"
      refute body =~ "4200 ms"
    end

    test "a challenge without a selection keeps its area and no challenge label" do
      r = report(%{area: "challenge", quest_id: nil, issue: nil, context: %{}})
      bead = Bead.build(r)
      assert "area-challenge" in bead.labels
      refute Enum.any?(bead.labels, &String.starts_with?(&1, "challenge-"))
      assert bead.title =~ "Challenges"
      refute bead.title =~ "Gwynneth"
      refute bead.description =~ "State unavailable"
    end

    test "the description carries the context but never the character's name, account or addresses" do
      text = Bead.description(report())
      assert text =~ "Hunting Nex"
      assert text =~ "objective 767"
      assert text =~ "0/10"
      assert text =~ "Warrior level 3"
      assert text =~ "Northern Wilds"
      assert text =~ "Rapid Strike"
      assert text =~ "client build 16042" or text =~ "Client build 16042"
      assert text =~ "<player> killed five Nex"
      assert text =~ "[warning] [Quest] <player> objective 767 not advanced"
      assert text =~ "/admin/bug-reports/12"
      refute text =~ "Gwynneth"
    end
  end

  describe "Replies" do
    test "every decision has a short, plain text; staff's note is appended" do
      r = report()

      for status <- ~w(confirmed fixed wont_fix duplicate closed) do
        {subject, body} = Replies.text(r, status)
        assert subject != ""
        assert body =~ "Hunting Nex"
        assert body =~ "of 12 October"
        assert body =~ "You wrote: \"Gwynneth killed five Nex and it says 0 of 10\""
        assert String.length(body) < 600
      end

      {_, body} = Replies.text(r, "fixed", "It is live on the next restart.")
      assert String.ends_with?(body, "\n\nIt is live on the next restart.")
    end

    test "a report with no quest names its area" do
      {_, body} = Replies.text(report(%{context: %{}, area: "housing"}), "fixed")
      assert body =~ "housing"
    end

    test "a long report is quoted shortened at a word, an empty one not at all" do
      long = String.duplicate("the turret keeps shooting me ", 20)
      {_, body} = Replies.text(report(%{description: long}), "duplicate")
      [_, quote] = Regex.run(~r/You wrote: "([^"]*)"/, body)
      head = String.trim_trailing(quote, "…")
      assert quote != head
      assert String.starts_with?(long, head <> " ")
      assert String.length(quote) <= 161

      {_, body} = Replies.text(report(%{description: ""}), "duplicate")
      refute body =~ "You wrote"
      assert body =~ "October. Another player"
    end
  end
end

defmodule BezgelorWorld.BugReport.InstanceLabelTest do
  @moduledoc """
  A report says which server instance it was filed on (docs/design/instances.md): its bead's first
  line and labels, and the reply and retest mail the player gets.
  """
  # Changes the realm configuration in application env: not async.
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorDb.Schema.BugReport
  alias BezgelorWorld.BugReport.{Bead, Replies}

  setup do
    instance = Application.get_env(:bezgelor_world, :instance)
    realm_id = Application.get_env(:bezgelor_realm, :realm_id)
    Application.put_env(:bezgelor_world, :instance, name: "testing")
    Application.put_env(:bezgelor_realm, :realm_id, 2)

    on_exit(fn ->
      if instance,
        do: Application.put_env(:bezgelor_world, :instance, instance),
        else: Application.delete_env(:bezgelor_world, :instance)

      if realm_id,
        do: Application.put_env(:bezgelor_realm, :realm_id, realm_id),
        else: Application.delete_env(:bezgelor_realm, :realm_id)
    end)
  end

  defp report(realm_id) do
    %BugReport{
      id: 7,
      realm_id: realm_id,
      account_id: 1,
      character_id: 9,
      source: "field_kit",
      area: "quest",
      issue: "didnt_count",
      quest_id: 3480,
      description: "it says 0 of 10",
      inserted_at: ~U[2026-10-23 10:00:00.000000Z],
      context: %{"quest" => %{"title" => "Hunting Nex"}}
    }
  end

  test "the bead names the testing server in its first line and its labels" do
    bead = Bead.build(report(2))

    assert bead.description =~
             ~r/\APlayer report #7 \(field_kit, [^)]+\) on Testing \(realm 2\)\./

    assert "realm-2" in bead.labels
    assert "instance-testing" in bead.labels
  end

  test "a report from before reports had a realm is this server's" do
    assert BugReport.realm_id(report(nil)) == 2
    assert "instance-testing" in Bead.labels(report(nil))
  end

  test "a report of another realm is labelled by its id only" do
    labels = Bead.labels(report(1))
    assert "realm-1" in labels
    refute Enum.any?(labels, &String.starts_with?(&1, "instance-"))
    assert Bead.realm_text(report(1)) == "Realm 1"
  end

  test "the reply and the retest thanks say which server the report was about" do
    for status <- ~w(confirmed fixed verified) do
      {_subject, body} = Replies.text(report(2), status)
      assert body =~ "of 23 October on the Testing server", status
    end
  end

  test "a reply is mailed only by the realm the report was filed on" do
    assert Replies.send(report(1), "fixed", nil) == {:error, :other_realm}
  end
end
