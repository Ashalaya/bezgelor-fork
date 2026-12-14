defmodule BezgelorDb.TestPlans do
  @moduledoc """
  Test plans in the Field Kit (docs/design/field-kit-testing.md): a plan's cases, the results
  testers report and what each tester's list shows. Whether a case is settled is computed from its
  results by `BezgelorDb.TestPlans.Quorum`, never stored, so a changed rule applies to old results.

  Plans are data, a JSON file per release that an operator loads (`seed_file/2`; nothing ships in the
  repository, a plan is written for the build under test): `seed/2` creates or updates a plan and its cases by
  their keys and never touches results.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{TestCase, TestPlan, TestResult}
  alias BezgelorDb.TestPlans.Quorum

  @type row :: %{case: TestCase.t(), state: Quorum.state(), results: [TestResult.t()]}

  @doc """
  Create or update a plan from its data (`"key"`, `"title"`, `"cases"`: each with `"key"`,
  `"title"`, `"priority"`, `"area"`, `"who"`, `"steps"`, `"expected"`). Cases are matched by key;
  a case no longer in the data is left as it is. `active: true` makes it the one active plan.
  """
  @spec seed(map(), keyword()) :: {:ok, TestPlan.t()} | {:error, term()}
  def seed(%{"key" => key, "title" => title, "cases" => cases}, opts \\ []) do
    active = Keyword.get(opts, :active, false)

    Repo.transaction(fn ->
      if active, do: Repo.update_all(TestPlan, set: [active: false])

      plan =
        (Repo.get_by(TestPlan, key: key) || %TestPlan{})
        |> TestPlan.changeset(%{key: key, title: title, active: active})
        |> Repo.insert_or_update()
        |> ok_or_rollback()

      cases
      |> Enum.with_index()
      |> Enum.each(fn {data, i} ->
        (Repo.get_by(TestCase, plan_id: plan.id, key: data["key"]) || %TestCase{})
        |> TestCase.changeset(%{
          plan_id: plan.id,
          key: data["key"],
          title: data["title"],
          priority: data["priority"],
          area: data["area"],
          who: data["who"],
          steps: data["steps"] || [],
          expected: data["expected"],
          position: i
        })
        |> Repo.insert_or_update()
        |> ok_or_rollback()
      end)

      plan
    end)
  end

  @doc "Seed a plan from a JSON file (active)."
  @spec seed_file(Path.t(), keyword()) :: {:ok, TestPlan.t()} | {:error, term()}
  def seed_file(path, opts \\ [active: true]) do
    with {:ok, text} <- File.read(path), {:ok, data} <- Jason.decode(text), do: seed(data, opts)
  end

  defp ok_or_rollback({:ok, value}), do: value
  defp ok_or_rollback({:error, reason}), do: Repo.rollback(reason)

  @doc "The active plan, or nil."
  @spec active_plan() :: TestPlan.t() | nil
  def active_plan, do: Repo.one(from(p in TestPlan, where: p.active, limit: 1))

  @doc "A plan's case by its key, or nil."
  @spec get_case(integer(), String.t()) :: TestCase.t() | nil
  def get_case(plan_id, key), do: Repo.get_by(TestCase, plan_id: plan_id, key: key)

  @doc "A case's results, oldest first."
  @spec results(TestCase.t()) :: [TestResult.t()]
  def results(%TestCase{id: id}) do
    Repo.all(from(r in TestResult, where: r.case_id == ^id, order_by: [asc: r.id]))
  end

  @doc """
  Every case of `plan` (default: the active one) with its state and results, by priority then
  the plan's order: the staff page.
  """
  @spec summary(TestPlan.t() | nil) :: [row()]
  def summary(plan \\ active_plan())
  def summary(nil), do: []

  def summary(%TestPlan{id: plan_id}) do
    cases =
      Repo.all(
        from(c in TestCase,
          where: c.plan_id == ^plan_id,
          order_by: [asc: c.priority, asc: c.position]
        )
      )

    results =
      Repo.all(
        from(r in TestResult,
          join: c in TestCase,
          on: c.id == r.case_id,
          where: c.plan_id == ^plan_id,
          order_by: [asc: r.id]
        )
      )
      |> Enum.group_by(& &1.case_id)

    for c <- cases do
      rs = Map.get(results, c.id, [])
      %{case: c, state: Quorum.state(c.priority, rs), results: rs}
    end
  end

  @doc """
  The cases of the active plan the list of `account_id` shows (`Quorum.visible?/4`; `owner: true`
  for the owner), by priority.
  """
  @spec list_for(integer(), keyword()) :: [row()]
  def list_for(account_id, opts \\ []) do
    Enum.filter(summary(), &Quorum.visible?(&1.case.priority, &1.results, account_id, opts))
  end

  @doc """
  Store a result for `test_case` (`account_id`, `verdict`, and optionally `character_id`, `note`,
  `build`, `owner`, `bug_report_id`, `context`) and answer the case's state after it.
  """
  @spec report(TestCase.t(), map()) :: {:ok, Quorum.state()} | {:error, Ecto.Changeset.t()}
  def report(%TestCase{} = test_case, attrs) do
    changeset = TestResult.changeset(%TestResult{}, Map.put(attrs, :case_id, test_case.id))

    with {:ok, _result} <- Repo.insert(changeset) do
      {:ok, Quorum.state(test_case.priority, results(test_case))}
    end
  end
end
