defmodule BezgelorPortalWeb.Admin.TestPlanLive do
  @moduledoc """
  The test plan for staff (`testing.view`; recording the owner's deciding result needs
  `testing.decide`), docs/design/field-kit-testing.md: every case of the active plan, P1 first,
  with its state as `BezgelorDb.TestPlans.Quorum` computes it (open, one report, agreed pass,
  agreed fail, escalated, done by the owner) and every result (the tester as an account id, the
  build, the verdict, the note, the bug report a fail filed, the time). Filters by priority, state
  and build. Escalated cases are listed again under "Needs the owner" with the two conflicting
  results side by side; the owner records a deciding result there (`TestPlans.report/2` with
  `owner: true`, audited as `testing.decide`).

  Testers do not need this page: their list is in the game (`/c test list`, the Field Kit).
  Accounts are shown by id only, never by email.
  """
  use BezgelorPortalWeb, :live_view

  alias BezgelorDb.{Authorization, TestPlans}
  alias BezgelorWorld.BugReport.Context
  alias BezgelorWorld.Testing

  @states [
    {"open", "open"},
    {"one_report", "one report"},
    {"agreed_pass", "agreed pass"},
    {"agreed_fail", "agreed fail"},
    {"escalated", "escalated"},
    {"decided", "done (owner)"}
  ]

  @filters ~w(priority state build)

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Test plan",
       states: @states,
       params: %{},
       plan: nil,
       rows: [],
       shown: [],
       escalated: [],
       builds: [],
       state_counts: %{},
       priority_counts: %{},
       notice: nil,
       can_decide:
         Authorization.has_permission?(socket.assigns.current_account, Testing.owner_key())
     ), layout: {BezgelorPortalWeb.Layouts, :admin}}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, socket |> assign(params: Map.take(params, @filters)) |> load()}
  end

  @impl true
  def handle_event("filter", form, socket) do
    params = form |> Map.take(@filters) |> Enum.reject(fn {_k, v} -> v == "" end) |> Map.new()
    {:noreply, push_patch(socket, to: ~p"/admin/testing?#{params}")}
  end

  def handle_event("decide", %{"case" => key, "verdict" => verdict} = form, socket) do
    account = socket.assigns.current_account
    note = form |> Map.get("note", "") |> to_string() |> String.trim()

    result =
      with true <-
             Authorization.has_permission?(account, Testing.owner_key()) || {:error, :not_owner},
           true <- verdict in ~w(pass fail) || {:error, :bad_verdict},
           %{} = plan <- TestPlans.active_plan() || {:error, :no_plan},
           %{} = test_case <- TestPlans.get_case(plan.id, key) || {:error, :no_case},
           :escalated <- current_state(test_case) || {:error, :not_escalated},
           {:ok, state} <-
             TestPlans.report(test_case, %{
               account_id: account.id,
               verdict: verdict,
               note: if(note == "", do: nil, else: note),
               build: Context.server_commit(),
               owner: true
             }) do
        Authorization.log_action(account, "testing.decide", "test_case", test_case.id, %{
          plan: plan.key,
          case: key,
          verdict: verdict
        })

        {:ok, "#{key}: #{verdict} recorded (#{Testing.state_text(state)})."}
      end

    notice =
      case result do
        {:ok, text} ->
          {:info, text}

        {:error, :not_owner} ->
          {:error, "Only the owner records a deciding result (testing.decide)."}

        {:error, :bad_verdict} ->
          {:error, "Decide pass or fail."}

        {:error, :no_plan} ->
          {:error, "No test plan is active."}

        {:error, :no_case} ->
          {:error, "The active test plan has no case #{key}."}

        {:error, :not_escalated} ->
          {:error, "#{key} is not escalated; decide escalated cases here."}

        {:error, %Ecto.Changeset{} = cs} ->
          {:error, "Not recorded: #{inspect(cs.errors)}"}

        _other ->
          {:error, "Not recorded."}
      end

    {:noreply, socket |> assign(notice: notice) |> load()}
  end

  def handle_event("decide", _form, socket),
    do: {:noreply, assign(socket, notice: {:error, "Decide pass or fail."})}

  defp current_state(test_case) do
    case BezgelorDb.TestPlans.Quorum.state(test_case.priority, TestPlans.results(test_case)) do
      :escalated -> :escalated
      _ -> nil
    end
  end

  defp load(socket) do
    plan = TestPlans.active_plan()
    rows = for row <- TestPlans.summary(plan), do: Map.put(row, :slug, slug(row.state))
    params = socket.assigns.params

    assign(socket,
      plan: plan,
      rows: rows,
      shown: filter(rows, params),
      escalated:
        for(row <- rows, row.slug == "escalated", do: Map.put(row, :sides, sides(row.results))),
      builds:
        rows
        |> Enum.flat_map(& &1.results)
        |> Enum.map(& &1.build)
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()
        |> Enum.sort(),
      state_counts: Enum.frequencies_by(rows, & &1.slug),
      priority_counts: Enum.frequencies_by(rows, & &1.case.priority)
    )
  end

  defp filter(rows, params) do
    build = params["build"]

    rows
    |> Enum.filter(fn row ->
      (params["priority"] in [nil, ""] or to_string(row.case.priority) == params["priority"]) and
        (params["state"] in [nil, ""] or row.slug == params["state"]) and
        (build in [nil, ""] or Enum.any?(row.results, &(&1.build == build)))
    end)
    |> Enum.map(fn row ->
      if build in [nil, ""],
        do: row,
        else: %{row | results: Enum.filter(row.results, &(&1.build == build))}
    end)
  end

  @doc false
  def slug(:open), do: "open"
  def slug({:waiting, _have, _need}), do: "one_report"
  def slug({:done, "pass"}), do: "agreed_pass"
  def slug({:done, _fail}), do: "agreed_fail"
  def slug(:escalated), do: "escalated"
  def slug({:decided, _verdict}), do: "decided"

  defp state_label({:decided, verdict}), do: "done: owner #{verdict}"
  defp state_label({:waiting, have, need}), do: "one report (#{have} of #{need})"
  defp state_label(state), do: List.keyfind(@states, slug(state), 0) |> elem(1)

  # The two results that disagree: each tester's latest pass or fail counts (as in the quorum);
  # the latest pass and the latest fail among them.
  defp sides(results) do
    latest =
      results
      |> Enum.filter(&(&1.verdict in ~w(pass fail) and not &1.owner))
      |> Enum.reduce(%{}, &Map.put(&2, &1.account_id, &1))
      |> Map.values()
      |> Enum.sort_by(& &1.id)

    %{
      pass: latest |> Enum.filter(&(&1.verdict == "pass")) |> List.last(),
      fail: latest |> Enum.filter(&(&1.verdict == "fail")) |> List.last(),
      count: length(latest)
    }
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <div>
        <h1 class="text-2xl font-bold">Test plan</h1>
        <p class="text-base-content/70">
          <span :if={@plan}>{@plan.title} ({@plan.key}).</span>
          Testers report in the game with <SiteComponents.game_command>/c test report</SiteComponents.game_command>.
          P1 to P3 need the same verdict from two testers, P4 one; testers who disagree escalate the case to the owner.
        </p>
      </div>

      <div
        :if={@notice}
        id="notice"
        role="status"
        aria-live="polite"
        class={[
          "alert",
          elem(@notice, 0) == :error && "alert-error",
          elem(@notice, 0) == :info && "alert-info"
        ]}
      >
        {elem(@notice, 1)}
      </div>

      <p :if={!@plan} class="text-base-content/50" id="no-plan">
        No test plan is active on this server.
      </p>

      <div :if={@plan} class="space-y-2">
        <div class="flex gap-2 flex-wrap text-sm" id="state-counts" aria-label="Cases by state">
          <span :for={{s, label} <- @states} class={["badge", state_class(s)]}>
            {label}: {Map.get(@state_counts, s, 0)}
          </span>
        </div>
        <div class="flex gap-2 flex-wrap text-sm" id="priority-counts" aria-label="Cases by priority">
          <span :for={p <- 1..4} class="badge badge-outline">
            P{p}: {Map.get(@priority_counts, p, 0)}
          </span>
        </div>
      </div>

      <section :if={@plan} id="needs-owner" aria-labelledby="needs-owner-title" class="space-y-3">
        <h2 id="needs-owner-title" class="text-xl font-semibold">
          Needs the owner ({length(@escalated)})
        </h2>
        <p :if={@escalated == []} class="text-base-content/50">No case is escalated.</p>
        <div :for={row <- @escalated} id={"escalated-#{row.case.key}"} class="card bg-base-100 shadow">
          <div class="card-body space-y-3">
            <h3 class="card-title text-base">
              <span class="badge badge-outline">P{row.case.priority}</span>
              {row.case.key}: {row.case.title}
            </h3>
            <p :if={row.sides.count > 2} class="text-sm text-base-content/70">
              {row.sides.count} testers reported; the latest pass and the latest fail are shown.
            </p>
            <div class="grid grid-cols-1 md:grid-cols-2 gap-3">
              <.side :if={row.sides.pass} result={row.sides.pass} class="side-pass" />
              <.side :if={row.sides.fail} result={row.sides.fail} class="side-fail" />
            </div>
            <form
              :if={@can_decide}
              method="post"
              id={"decide-#{row.case.key}"}
              phx-submit="decide"
              class="flex flex-wrap items-end gap-2"
            >
              <input type="hidden" name="case" value={row.case.key} />
              <label class="form-control">
                <span class="label-text">Deciding verdict</span>
                <select name="verdict" class="select select-bordered select-sm">
                  <option value="pass">pass</option>
                  <option value="fail">fail</option>
                </select>
              </label>
              <label class="form-control grow">
                <span class="label-text">Note (optional)</span>
                <input type="text" name="note" maxlength="500" class="input input-bordered input-sm" />
              </label>
              <button type="submit" class="btn btn-sm btn-primary">Record the owner's result</button>
            </form>
          </div>
        </div>
      </section>

      <form
        :if={@plan}
        id="filters"
        method="post"
        phx-change="filter"
        class="flex flex-wrap gap-2"
      >
        <label class="form-control">
          <span class="label-text">Priority</span>
          <select name="priority" class="select select-bordered select-sm">
            <option value="">Any priority</option>
            <option :for={p <- 1..4} value={p} selected={@params["priority"] == to_string(p)}>
              P{p}
            </option>
          </select>
        </label>
        <label class="form-control">
          <span class="label-text">State</span>
          <select name="state" class="select select-bordered select-sm">
            <option value="">Any state</option>
            <option :for={{s, label} <- @states} value={s} selected={@params["state"] == s}>
              {label}
            </option>
          </select>
        </label>
        <label class="form-control">
          <span class="label-text">Build</span>
          <select name="build" class="select select-bordered select-sm">
            <option value="">Any build</option>
            <option :for={b <- @builds} value={b} selected={@params["build"] == b}>{b}</option>
          </select>
        </label>
      </form>

      <div :if={@plan} class="overflow-x-auto">
        <table class="table table-sm" id="test-cases">
          <caption class="sr-only">Test cases, P1 first, with their state and results</caption>
          <thead>
            <tr>
              <th scope="col">Priority</th>
              <th scope="col">Case</th>
              <th scope="col">State</th>
              <th scope="col">Results</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- @shown} id={"case-#{row.case.key}"} class="align-top">
              <td><span class="badge badge-outline">P{row.case.priority}</span></td>
              <td>
                <span class="font-mono">{row.case.key}</span> {row.case.title}
                <span :if={row.case.area} class="block text-xs text-base-content/60">
                  {row.case.area}
                </span>
              </td>
              <td>
                <span
                  data-state={row.slug}
                  class={["badge badge-sm whitespace-nowrap", state_class(row.slug)]}
                >
                  {state_label(row.state)}
                </span>
              </td>
              <td>
                <span :if={row.results == []} class="text-base-content/50">No results</span>
                <ul class="space-y-1">
                  <li :for={r <- row.results} class="result text-sm">
                    <.result_line result={r} />
                  </li>
                </ul>
              </td>
            </tr>
          </tbody>
        </table>
        <p :if={@shown == []} class="text-base-content/50 py-4">No cases match.</p>
      </div>
    </div>
    """
  end

  attr :result, :any, required: true
  attr :class, :string, required: true

  defp side(assigns) do
    ~H"""
    <div class={["border border-base-300 rounded-box p-3 text-sm", @class]}>
      <.result_line result={@result} />
    </div>
    """
  end

  attr :result, :any, required: true

  defp result_line(assigns) do
    ~H"""
    <span class={["badge badge-xs", verdict_class(@result.verdict)]}>{@result.verdict}</span>
    <span>account {@result.account_id}</span><span :if={@result.owner}> (owner)</span>
    &middot; <span class="font-mono">{@result.build || "no build"}</span>
    &middot;
    <time datetime={DateTime.to_iso8601(@result.inserted_at)}>
      {Calendar.strftime(@result.inserted_at, "%Y-%m-%d %H:%M UTC")}
    </time>
    <span :if={@result.bug_report_id}>
      &middot;
      <a href={"/admin/bug-reports/#{@result.bug_report_id}"} class="link link-primary">
        report {@result.bug_report_id}
      </a>
    </span>
    <span :if={@result.note} class="block text-base-content/80 whitespace-pre-wrap">
      {@result.note}
    </span>
    """
  end

  defp state_class("open"), do: "badge-ghost"
  defp state_class("one_report"), do: "badge-info"
  defp state_class("agreed_pass"), do: "badge-success"
  defp state_class("agreed_fail"), do: "badge-error"
  defp state_class("escalated"), do: "badge-warning"
  defp state_class("decided"), do: "badge-neutral"

  defp verdict_class("pass"), do: "badge-success"
  defp verdict_class("fail"), do: "badge-error"
  defp verdict_class(_comment), do: "badge-ghost"
end
