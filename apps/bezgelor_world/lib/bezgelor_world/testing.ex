defmodule BezgelorWorld.Testing do
  @moduledoc """
  The test plan in the game (docs/design/field-kit-testing.md): the actions behind `/c test` and
  the Field Kit's `tests.*` ops, one function each, so both doors run the same code.

    * `list/1`: the active plan's cases this tester's list shows (`BezgelorDb.TestPlans.list_for/2`),
      by priority.
    * `setup_line/4`: one command line of a case's step, run exactly as typed
      (`BezgelorWorld.Handler.ClientChatHandler.run_typed/3`): its own command's permission and
      audit entry. The add-on names the case, step and line; it never sends a command.
    * `report/4`: a Pass, Fail or Comment. A Fail files a normal bug report (with the position,
      quest state and build the report context captures) linked to the result.

  The caller has checked `/c test list|setup|report`'s permission (`quests.modify`, or the tester
  tools on a testing realm). The owner is an account holding `testing.decide`.
  """

  alias BezgelorDb.Authorization
  alias BezgelorDb.Schema.TestResult
  alias BezgelorDb.TestPlans
  alias BezgelorWorld.BugReport.{Context, Reports}

  @owner_key "testing.decide"

  @doc "The permission that makes an account the owner (its verdict settles a case alone)."
  def owner_key, do: @owner_key

  @doc "Whether the account is the owner."
  @spec owner?(integer() | nil) :: boolean()
  def owner?(account_id) when is_integer(account_id),
    do: Authorization.has_permission?(account_id, @owner_key)

  def owner?(_), do: false

  @doc "The cases this account's list shows: `{:ok, data, lines}`."
  def list(session) do
    account_id = session[:account_id]

    case TestPlans.active_plan() do
      nil ->
        {:ok, %{plan: nil, cases: [], max_note: TestResult.max_note()},
         ["No test plan is active on this server."]}

      plan ->
        rows = TestPlans.list_for(account_id, owner: owner?(account_id))
        cases = Enum.map(rows, &case_data/1)

        lines =
          ["Test plan #{plan.title}: #{length(cases)} case(s) for you."] ++
            Enum.map(cases, &"P#{&1.priority} #{&1.key}: #{&1.title} (#{&1.state})")

        {:ok, %{plan: plan.key, title: plan.title, cases: cases, max_note: TestResult.max_note()},
         lines}
    end
  end

  defp case_data(%{case: c, state: state}) do
    %{
      key: c.key,
      title: c.title,
      priority: c.priority,
      area: c.area,
      who: c.who,
      state: state_text(state),
      steps:
        Enum.map(c.steps, fn s ->
          %{label: s["label"], commands: s["commands"] || [], check: s["check"]}
        end)
    }
  end

  @doc "A case's state in a word or two."
  def state_text(:open), do: "open"
  def state_text({:waiting, have, need}), do: "#{have} of #{need}"
  def state_text({:done, verdict}), do: verdict
  def state_text(:escalated), do: "escalated"
  def state_text({:decided, verdict}), do: "owner: #{verdict}"

  @doc """
  The command line `line` (1-based) of step `step` of case `key` in the active plan:
  `{:ok, words}` or `{:error, reason}`.
  """
  @spec setup_line(String.t(), pos_integer(), pos_integer()) ::
          {:ok, [String.t()]} | {:error, :no_plan | :no_case | :no_step | :no_line}
  def setup_line(key, step, line) do
    with plan when not is_nil(plan) <- TestPlans.active_plan() || {:error, :no_plan},
         c when not is_nil(c) <- TestPlans.get_case(plan.id, key) || {:error, :no_case},
         s when is_map(s) <- Enum.at(c.steps, step - 1) || {:error, :no_step},
         text when is_binary(text) <- Enum.at(s["commands"] || [], line - 1) || {:error, :no_line} do
      {:ok, String.split(text)}
    end
  end

  @doc """
  Store a tester's result for case `key`: `{:ok, data, lines}` or `{:error, reason}`. A Fail files
  a bug report first (`BezgelorWorld.BugReport.Reports.file/3`, source `field_kit`).
  """
  def report(session, key, verdict, note) do
    note = note |> to_string() |> String.trim()
    account_id = session[:account_id]

    with true <- verdict in TestResult.verdicts() || {:error, :bad_verdict},
         plan when not is_nil(plan) <- TestPlans.active_plan() || {:error, :no_plan},
         c when not is_nil(c) <- TestPlans.get_case(plan.id, key) || {:error, :no_case},
         {:ok, bug_id, context} <- maybe_file(session, verdict, c, plan, note),
         {:ok, state} <-
           TestPlans.report(c, %{
             account_id: account_id,
             character_id: session[:character_id],
             verdict: verdict,
             note: if(note == "", do: nil, else: note),
             build: Context.server_commit(),
             owner: owner?(account_id),
             bug_report_id: bug_id,
             context: context
           }) do
      lines =
        ["#{key}: #{verdict} recorded (#{state_text(state)})."] ++
          if(bug_id,
            do: ["Bug report #{bug_id} filed with your position and quest state."],
            else: []
          )

      {:ok, %{key: key, verdict: verdict, state: state_text(state), bug_report_id: bug_id}, lines}
    else
      {:error, %Ecto.Changeset{} = changeset} -> {:error, {:invalid, changeset_text(changeset)}}
      {:error, _} = error -> error
    end
  end

  defp maybe_file(session, "fail", c, plan, note) do
    context =
      session
      |> Context.capture()
      |> Map.put("test_case", %{"plan" => plan.key, "case" => c.key, "priority" => c.priority})

    attrs = %{
      source: "field_kit",
      area: :other,
      description: String.slice("Test #{c.key} failed: #{note}", 0, 500)
    }

    case Reports.file(session, attrs, context: context) do
      {:ok, report} -> {:ok, report.id, %{"bug_report" => report.id}}
      # The result still counts; the report limits (one a minute) must not lose a verdict.
      {:error, reason} -> {:ok, nil, %{"bug_report_refused" => to_string(reason)}}
    end
  end

  defp maybe_file(_session, _verdict, _case, _plan, _note), do: {:ok, nil, %{}}

  defp changeset_text(changeset) do
    changeset.errors
    |> Enum.map(fn {field, {message, _}} -> "#{field} #{message}" end)
    |> Enum.join(", ")
  end

  @doc "A refusal in one line."
  def refusal(:bad_verdict), do: "Report pass, fail or comment."
  def refusal(:no_plan), do: "No test plan is active on this server."
  def refusal(:no_case), do: "The active test plan has no such case."
  def refusal(:no_step), do: "That case has no such step."
  def refusal(:no_line), do: "That step has no such command line."
  def refusal({:invalid, text}), do: "Not recorded: #{text}."
end
