defmodule BezgelorDb.TestPlansTest do
  use BezgelorDb.DataCase, async: false

  alias BezgelorDb.TestPlans

  @plan %{
    "key" => "t-1",
    "title" => "Test plan",
    "cases" => [
      %{
        "key" => "C1",
        "title" => "Text change",
        "priority" => 4,
        "steps" => [%{"label" => "Read it", "commands" => []}]
      },
      %{
        "key" => "A1",
        "title" => "Blocks progress",
        "priority" => 1,
        "steps" => [
          %{"label" => "Set up", "commands" => ["quest setup 7023 level 9 add"], "check" => "x"}
        ]
      },
      %{"key" => "B1", "title" => "Core flow", "priority" => 2, "steps" => []}
    ]
  }

  setup do
    {:ok, plan} = TestPlans.seed(@plan, active: true)
    %{plan: plan}
  end

  test "the active plan's cases come in priority order" do
    assert TestPlans.active_plan().key == "t-1"
    assert Enum.map(TestPlans.list_for(1), & &1.case.key) == ["A1", "B1", "C1"]
  end

  test "seeding again updates the cases and keeps the results", %{plan: plan} do
    {:ok, _} =
      TestPlans.report(TestPlans.get_case(plan.id, "A1"), %{account_id: 1, verdict: "pass"})

    changed = put_in(@plan, ["cases", Access.at(1), "title"], "Renamed")
    {:ok, plan} = TestPlans.seed(changed, active: true)

    a1 = TestPlans.get_case(plan.id, "A1")
    assert a1.title == "Renamed"
    assert length(TestPlans.results(a1)) == 1
  end

  test "a case a tester reported leaves that tester's list and stays on the others' until settled",
       %{plan: plan} do
    a1 = TestPlans.get_case(plan.id, "A1")
    assert {:ok, {:waiting, 1, 2}} = TestPlans.report(a1, %{account_id: 1, verdict: "pass"})

    refute "A1" in keys(TestPlans.list_for(1))
    assert "A1" in keys(TestPlans.list_for(2))

    assert {:ok, {:done, "pass"}} = TestPlans.report(a1, %{account_id: 2, verdict: "pass"})
    refute "A1" in keys(TestPlans.list_for(3))
  end

  test "a P4 case is settled by one result", %{plan: plan} do
    c1 = TestPlans.get_case(plan.id, "C1")
    assert {:ok, {:done, "fail"}} = TestPlans.report(c1, %{account_id: 1, verdict: "fail"})
    refute "C1" in keys(TestPlans.list_for(2))
  end

  test "disagreement escalates: the owner sees the case, testers do not", %{plan: plan} do
    b1 = TestPlans.get_case(plan.id, "B1")
    {:ok, _} = TestPlans.report(b1, %{account_id: 1, verdict: "pass"})
    assert {:ok, :escalated} = TestPlans.report(b1, %{account_id: 2, verdict: "fail"})

    refute "B1" in keys(TestPlans.list_for(3))
    assert "B1" in keys(TestPlans.list_for(9, owner: true))

    assert {:ok, {:decided, "fail"}} =
             TestPlans.report(b1, %{account_id: 9, verdict: "fail", owner: true})

    refute "B1" in keys(TestPlans.list_for(9, owner: true))
  end

  test "a comment needs words and does not count", %{plan: plan} do
    a1 = TestPlans.get_case(plan.id, "A1")

    assert {:error, %Ecto.Changeset{}} =
             TestPlans.report(a1, %{account_id: 1, verdict: "comment"})

    assert {:ok, :open} = TestPlans.report(a1, %{account_id: 1, verdict: "comment", note: "odd"})
    assert "A1" in keys(TestPlans.list_for(1))
  end

  test "the summary gives every case with its state and results", %{plan: plan} do
    {:ok, _} =
      TestPlans.report(TestPlans.get_case(plan.id, "C1"), %{account_id: 1, verdict: "pass"})

    rows = TestPlans.summary(plan)
    assert Enum.map(rows, & &1.case.key) == ["A1", "B1", "C1"]
    assert %{state: {:done, "pass"}, results: [_]} = Enum.find(rows, &(&1.case.key == "C1"))
  end

  @tag :tmp_dir
  test "a plan file loads with seed_file/2 and a second load keeps the results", %{tmp_dir: dir} do
    path = Path.join(dir, "file-plan.json")

    File.write!(
      path,
      Jason.encode!(%{
        "key" => "file-plan",
        "title" => "From a file",
        "cases" => [
          %{
            "key" => "F1",
            "title" => "First",
            "priority" => 2,
            "steps" => [%{"label" => "Step 1", "commands" => ["character level 9"]}]
          },
          %{"key" => "F2", "title" => "Second", "priority" => 4, "steps" => []}
        ]
      })
    )

    assert {:ok, plan} = TestPlans.seed_file(path)
    assert plan.active
    assert keys(TestPlans.summary(plan)) == ["F1", "F2"]

    {:ok, _} =
      TestPlans.report(TestPlans.get_case(plan.id, "F2"), %{account_id: 1, verdict: "pass"})

    assert {:ok, again} = TestPlans.seed_file(path)
    assert again.id == plan.id

    assert [%{state: {:done, "pass"}}] =
             Enum.filter(TestPlans.summary(again), &(&1.case.key == "F2"))
  end

  defp keys(rows), do: Enum.map(rows, & &1.case.key)
end
