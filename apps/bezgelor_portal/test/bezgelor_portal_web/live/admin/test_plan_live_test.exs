defmodule BezgelorPortalWeb.Admin.TestPlanLiveTest do
  @moduledoc """
  The staff page for the test plan (`testing.view`; the owner's deciding result needs
  `testing.decide`): every case of the active plan by priority with its quorum state and results,
  the escalated cases side by side, and the owner's decision (docs/design/field-kit-testing.md).
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  import Ecto.Query

  alias BezgelorDb.{Accounts, BugReports, Repo, TestPlans}
  alias BezgelorDb.Schema.AdminAuditLog

  @moduletag permissions: ["testing.view"]

  @plan %{
    "key" => "t-portal",
    "title" => "Portal plan",
    "cases" => [
      %{"key" => "D1", "title" => "Harmless wording", "priority" => 4, "steps" => []},
      %{"key" => "C1", "title" => "Polish the map", "priority" => 3, "steps" => []},
      %{"key" => "B1", "title" => "Core one report", "priority" => 2, "steps" => []},
      %{"key" => "B2", "title" => "Core agreed fail", "priority" => 2, "steps" => []},
      %{"key" => "A1", "title" => "Crash nobody tried", "priority" => 1, "steps" => []},
      %{"key" => "A2", "title" => "Crash agreed pass", "priority" => 1, "steps" => []},
      %{"key" => "A3", "title" => "Way out disputed", "priority" => 1, "steps" => []}
    ]
  }

  defp tester do
    {:ok, account} =
      Accounts.create_account(
        "tester#{System.unique_integer([:positive])}@test.local",
        "password"
      )

    account
  end

  defp result(plan, key, attrs) do
    {:ok, state} = TestPlans.report(TestPlans.get_case(plan.id, key), attrs)
    state
  end

  setup do
    {:ok, plan} = TestPlans.seed(@plan, active: true)
    t1 = tester()
    t2 = tester()
    owner = tester()

    {:ok, bug} =
      BugReports.create(%{
        account_id: t1.id,
        character_name: "Reporter",
        source: "field_kit",
        area: "other",
        description: "Test B2 failed: vendor empty"
      })

    {:waiting, 1, 2} = result(plan, "B1", %{account_id: t1.id, verdict: "pass", build: "aaa1111"})
    result(plan, "A2", %{account_id: t1.id, verdict: "pass", build: "aaa1111"})
    {:done, "pass"} = result(plan, "A2", %{account_id: t2.id, verdict: "pass", build: "aaa1111"})

    result(plan, "B2", %{
      account_id: t1.id,
      verdict: "fail",
      build: "aaa1111",
      note: "vendor empty",
      bug_report_id: bug.id
    })

    {:done, "fail"} = result(plan, "B2", %{account_id: t2.id, verdict: "fail", build: "aaa1111"})

    result(plan, "A3", %{
      account_id: t1.id,
      verdict: "pass",
      build: "aaa1111",
      note: "door opened"
    })

    :escalated =
      result(plan, "A3", %{
        account_id: t2.id,
        verdict: "fail",
        build: "bbb2222",
        note: "door stays shut"
      })

    {:decided, "pass"} =
      result(plan, "C1", %{account_id: owner.id, verdict: "pass", build: "bbb2222", owner: true})

    result(plan, "D1", %{account_id: t2.id, verdict: "comment", note: "reads fine to me"})

    %{plan: plan, t1: t1, t2: t2, bug: bug}
  end

  describe "who may open it" do
    test "staff without testing.view are sent back to the admin dashboard", %{conn: conn} do
      conn =
        Phoenix.ConnTest.init_test_session(conn, %{
          current_account_id: admin_account(["bugs.view"]).id
        })

      assert {:error, {:redirect, %{to: "/admin"}}} = live(conn, ~p"/admin/testing")
    end

    test "a tester (tester.tools only) is not staff and is refused", %{conn: conn} do
      conn =
        Phoenix.ConnTest.init_test_session(conn, %{
          current_account_id: admin_account(["tester.tools"]).id
        })

      assert {:error, {:redirect, %{to: to}}} = live(conn, ~p"/admin/testing")
      refute to == "/admin/testing"
    end

    test "testing.view opens it and is declared for the page" do
      assert BezgelorPortalWeb.AdminPages.requirement(BezgelorPortalWeb.Admin.TestPlanLive) ==
               "testing.view"

      assert BezgelorDb.Authorization.Registry.fetch!("testing.view").tier == "read"
    end
  end

  test "cases come P1 first with priority, title and a state badge for every quorum state",
       %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/admin/testing")

    order = Regex.scan(~r/id="case-([A-Z0-9]+)"/, html, capture: :all_but_first) |> List.flatten()
    assert order == ["A1", "A2", "A3", "B1", "B2", "C1", "D1"]

    assert has_element?(view, "#case-A1 [data-state=open]", "open")
    assert has_element?(view, "#case-B1 [data-state=one_report]", "one report")
    assert has_element?(view, "#case-A2 [data-state=agreed_pass]", "agreed pass")
    assert has_element?(view, "#case-B2 [data-state=agreed_fail]", "agreed fail")
    assert has_element?(view, "#case-A3 [data-state=escalated]", "escalated")
    assert has_element?(view, "#case-C1 [data-state=decided]", "done")
    # a comment is not a verdict
    assert has_element?(view, "#case-D1 [data-state=open]", "open")

    assert has_element?(view, "#case-A1", "P1")
    assert has_element?(view, "#case-A1", "Crash nobody tried")

    assert has_element?(view, "#state-counts", "escalated: 1")
    assert has_element?(view, "#state-counts", "open: 2")
    assert has_element?(view, "#priority-counts", "P1: 3")
    assert has_element?(view, "#priority-counts", "P2: 2")
  end

  test "each result shows the tester as an account label, build, verdict, note, bug report and time; no emails",
       %{conn: conn, t1: t1, t2: t2, bug: bug, admin: admin} do
    {:ok, view, html} = live(conn, ~p"/admin/testing")

    assert has_element?(view, "#case-B2 .result", "account #{t1.id}")
    assert has_element?(view, "#case-B2 .result", "aaa1111")
    assert has_element?(view, "#case-B2 .result", "fail")
    assert has_element?(view, "#case-B2 .result", "vendor empty")

    assert has_element?(
             view,
             ~s(#case-B2 a[href="/admin/bug-reports/#{bug.id}"]),
             "report #{bug.id}"
           )

    assert has_element?(view, "#case-D1 .result", "reads fine to me")
    assert html =~ ~r/\d{4}-\d{2}-\d{2} \d{2}:\d{2}/

    refute html =~ t1.email
    refute html =~ t2.email
    # the viewer's own address is in the layout's account menu, never in the page's content
    for id <- ~w(#test-cases #needs-owner #state-counts) do
      refute view |> element(id) |> render() =~ "@test.local"
    end

    refute view |> element("#test-cases") |> render() =~ admin.email
  end

  test "filters by priority, state and build", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/admin/testing")

    view |> form("#filters", %{"priority" => "2"}) |> render_change()
    assert_patch(view, ~p"/admin/testing?#{%{priority: "2"}}")
    assert has_element?(view, "#case-B1")
    refute has_element?(view, "#case-A1")

    {:ok, view, _} = live(conn, ~p"/admin/testing?#{%{state: "agreed_fail"}}")
    assert has_element?(view, "#case-B2")
    refute has_element?(view, "#case-B1")

    {:ok, view, _} = live(conn, ~p"/admin/testing?#{%{build: "bbb2222"}}")
    assert has_element?(view, "#case-A3")
    assert has_element?(view, "#case-C1")
    refute has_element?(view, "#case-B2")
  end

  test "the needs-the-owner list shows the escalated case's two results side by side",
       %{conn: conn, t1: t1, t2: t2} do
    {:ok, view, _} = live(conn, ~p"/admin/testing")

    assert has_element?(view, "#needs-owner #escalated-A3")
    refute has_element?(view, "#needs-owner #escalated-B2")
    assert has_element?(view, "#escalated-A3 .side-pass", "account #{t1.id}")
    assert has_element?(view, "#escalated-A3 .side-pass", "door opened")
    assert has_element?(view, "#escalated-A3 .side-fail", "account #{t2.id}")
    assert has_element?(view, "#escalated-A3 .side-fail", "door stays shut")
    assert has_element?(view, "#escalated-A3 .side-fail", "bbb2222")
    # without testing.decide there is nothing to press
    refute has_element?(view, "#decide-A3")
  end

  describe "the owner's decision" do
    @tag permissions: ["testing.view", "testing.decide"]
    test "records a deciding result through TestPlans, audited, and settles the case",
         %{conn: conn, plan: plan, admin: admin} do
      {:ok, view, _} = live(conn, ~p"/admin/testing")

      view
      |> form("#decide-A3", %{"verdict" => "fail", "note" => "the door must open"})
      |> render_submit()

      assert has_element?(view, "#case-A3 [data-state=decided]", "done")
      refute has_element?(view, "#needs-owner #escalated-A3")

      a3 = TestPlans.get_case(plan.id, "A3")
      decision = a3 |> TestPlans.results() |> List.last()
      assert decision.owner
      assert decision.account_id == admin.id
      assert decision.verdict == "fail"
      assert decision.note == "the door must open"

      audit =
        Repo.one(
          from(a in AdminAuditLog, where: a.action == "testing.decide" and a.target_id == ^a3.id)
        )

      assert audit.admin_account_id == admin.id
      assert audit.target_type == "test_case"
    end

    test "without testing.decide a decision sent anyway is refused and stores nothing",
         %{conn: conn, plan: plan} do
      {:ok, view, _} = live(conn, ~p"/admin/testing")

      render_hook(view, "decide", %{"case" => "A3", "verdict" => "pass", "note" => ""})

      assert has_element?(view, "#notice", "testing.decide")
      assert TestPlans.get_case(plan.id, "A3") |> TestPlans.results() |> length() == 2
    end

    @tag permissions: ["testing.view", "testing.decide"]
    test "a case that is not escalated cannot be decided from the page", %{conn: conn, plan: plan} do
      {:ok, view, _} = live(conn, ~p"/admin/testing")

      render_hook(view, "decide", %{"case" => "A1", "verdict" => "pass", "note" => ""})

      assert has_element?(view, "#notice", "not escalated")
      assert TestPlans.get_case(plan.id, "A1") |> TestPlans.results() == []
    end
  end
end
