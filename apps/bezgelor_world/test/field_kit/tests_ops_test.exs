defmodule BezgelorWorld.FieldKit.TestsOpsTest do
  @moduledoc """
  The test plan ops (`tests.list`, `tests.setup`, `tests.report`; docs/design/field-kit-testing.md)
  outside the world: the permission check and audit entry of the typed `/c test` command, a setup
  line behind its own command's permission, a result reaching the quorum, and a Fail filing a bug
  report linked to the result.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorDb.{Authorization, BugReports, Repo, TestPlans}
  alias BezgelorDb.Authorization.Sync
  alias BezgelorDb.Schema.TestResult
  alias BezgelorWorld.FieldKit.Requests

  @plan %{
    "key" => "ops-1",
    "title" => "Ops plan",
    "cases" => [
      %{
        "key" => "A1",
        "title" => "Core flow",
        "priority" => 2,
        "steps" => [%{"label" => "Step 1", "commands" => ["character level 9"]}]
      },
      %{"key" => "C6", "title" => "Wording", "priority" => 4, "steps" => []}
    ]
  }

  setup do
    ExUnit.CaptureIO.capture_io(fn -> Sync.run() end)
    {:ok, _} = TestPlans.seed(@plan, active: true)
    {account, character} = account_with_character()

    state = %{
      session_data: %{
        account_id: account.id,
        character_id: character.id,
        character_name: character.name
      }
    }

    {:ok, account: account, state: state}
  end

  defp role(account, name),
    do: {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name(name))

  defp reply(state, op, args \\ %{}) do
    {messages, _packets, _state} = Requests.handle(%{v: 1, id: 5, op: op, args: args}, state)
    messages |> List.last() |> Jason.decode!()
  end

  test "a player is refused every test op, and each refusal is audited as typed", %{
    account: account,
    state: state
  } do
    for {op, args} <- [
          {"tests.list", %{}},
          {"tests.setup", %{"case" => "A1", "step" => 1, "line" => 1}},
          {"tests.report", %{"case" => "A1", "verdict" => "pass"}}
        ] do
      assert %{
               "ok" => false,
               "error" => %{"code" => "forbidden", "permission" => "quests.modify"}
             } =
               reply(state, op, args)
    end

    entries = Authorization.list_audit_log(admin_id: account.id)

    assert Enum.all?(
             entries,
             &(&1.details["outcome"] == "denied" and &1.details["via"] == "field_kit" and
                 &1.details["verb"] == "test")
           )

    assert Repo.aggregate(TestResult, :count) == 0
  end

  test "hello offers the test ops to a tester only", %{account: account, state: state} do
    refute reply(state, "hello")["data"]["ops"]["tests.list"]
    role(account, "Tester")
    ops = reply(state, "hello")["data"]["ops"]
    assert ops["tests.list"] and ops["tests.setup"] and ops["tests.report"]
  end

  test "a tester lists the plan by priority and a reported case leaves their list", %{
    account: account,
    state: state
  } do
    role(account, "Tester")
    %{"ok" => true, "data" => %{"cases" => cases}} = reply(state, "tests.list")
    assert Enum.map(cases, & &1["key"]) == ["A1", "C6"]

    assert %{"ok" => true, "data" => %{"state" => "1 of 2"}} =
             reply(state, "tests.report", %{"case" => "A1", "verdict" => "pass", "note" => "fine"})

    %{"data" => %{"cases" => cases}} = reply(state, "tests.list")
    assert Enum.map(cases, & &1["key"]) == ["C6"]

    [entry | _] = Authorization.list_audit_log(admin_id: account.id)
    assert entry.details["via"] == "field_kit" and entry.details["permission"] == "tester.tools"
  end

  test "the list names the plan and the longest note a result may carry, for the panel", %{
    account: account,
    state: state
  } do
    role(account, "Tester")

    assert %{
             "ok" => true,
             "data" => %{"plan" => "ops-1", "title" => "Ops plan", "max_note" => 500}
           } =
             reply(state, "tests.list")

    Repo.update_all(BezgelorDb.Schema.TestPlan, set: [active: false])

    assert %{"ok" => true, "data" => %{"plan" => nil, "cases" => [], "max_note" => 500}} =
             reply(state, "tests.list")
  end

  test "a setup line runs as typed: outside the world the level command says so", %{
    account: account,
    state: state
  } do
    role(account, "Tester")

    assert %{"ok" => true, "data" => %{"command" => "/c character level 9"}} =
             reply(state, "tests.setup", %{"case" => "A1", "step" => 1, "line" => 1})

    commands =
      Authorization.list_audit_log(admin_id: account.id) |> Enum.map(& &1.details["command"])

    assert "character level 9" in commands and "test setup A1 1 1" in commands

    assert %{"ok" => false, "error" => %{"code" => "not_found"}} =
             reply(state, "tests.setup", %{"case" => "A1", "step" => 2, "line" => 1})
  end

  test "a Fail files a normal bug report linked to the result", %{account: account, state: state} do
    role(account, "Tester")

    assert %{"ok" => true, "data" => %{"bug_report_id" => bug_id, "state" => "fail"}} =
             reply(state, "tests.report", %{"case" => "C6", "verdict" => "fail", "note" => "typo"})

    report = BugReports.get(bug_id)
    assert report.account_id == account.id and report.source == "field_kit"
    assert report.description =~ "Test C6 failed: typo"
    assert report.context["test_case"]["case"] == "C6"
    assert Repo.get_by!(TestResult, bug_report_id: bug_id).verdict == "fail"
  end

  test "bad arguments are refused before any permission check", %{state: state} do
    assert %{"error" => %{"code" => "bad_request"}} =
             reply(state, "tests.report", %{"case" => "A1", "verdict" => "maybe"})

    assert %{"error" => %{"code" => "bad_request"}} =
             reply(state, "tests.setup", %{"case" => "A1; drop", "step" => 1, "line" => 1})
  end
end
