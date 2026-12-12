defmodule BezgelorPortalWeb.MyBugReportsLive do
  @moduledoc """
  All of the signed-in account's own bug reports, newest first, a page of
  `BezgelorDb.BugReports.per_page_max/0` at a time, each with the whole text the player wrote.
  The dashboard shows the ten newest and links here.

  Only the session's account is ever read: no parameter names an account or a report, and staff
  roles get nothing more here (staff read every report at `/admin/bug-reports`).
  """
  use BezgelorPortalWeb, :live_view

  alias BezgelorDb.BugReports
  alias BezgelorDb.Schema.BugReport
  alias BezgelorPortalWeb.DashboardLive

  def mount(_params, _session, socket) do
    total = BugReports.count_for_account(socket.assigns.current_account.id)
    {:ok, assign(socket, page_title: "My bug reports", total: total)}
  end

  def handle_params(params, _uri, socket) do
    per_page = BugReports.per_page_max()
    pages = max(div(socket.assigns.total + per_page - 1, per_page), 1)
    page = params |> Map.get("page") |> page_number() |> min(pages)
    reports = BugReports.page_for_account(socket.assigns.current_account.id, page, per_page)

    {:noreply, assign(socket, reports: reports, page: page, pages: pages)}
  end

  # Anything that is not a whole number from 1 up reads as the first page.
  defp page_number(text) when is_binary(text) do
    case Integer.parse(text) do
      {n, ""} when n >= 1 -> n
      _ -> 1
    end
  end

  defp page_number(_), do: 1

  def render(assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto">
      <.link navigate={~p"/dashboard"} class="link link-hover text-sm">&larr; Dashboard</.link>

      <section class="mt-2" id="my-bug-reports">
        <h1 class="text-2xl font-bold mb-1">My bug reports</h1>
        <p class="text-base-content/70 text-sm mb-3">
          Every problem you reported in the game with
          <SiteComponents.game_command>/c bug</SiteComponents.game_command>
          or the Report a Bug window, newest first, with all you wrote and what became of it.
          You have sent
          <span id="my-reports-total">{@total}</span> {if @total == 1, do: "report", else: "reports"}.
        </p>
        <p :if={@reports == []} class="text-base-content/50">
          You have not sent any reports. In the game, type
          <SiteComponents.game_command>/c bug</SiteComponents.game_command>
          in the chat window to start (<a href="/help/reporting-bugs" class="link">how it works</a>).
        </p>
        <div :if={@reports != []} class="overflow-x-auto">
          <table class="table table-sm bg-base-100">
            <thead>
              <tr>
                <th>#</th>
                <th>Sent</th>
                <th>About</th>
                <th>What you wrote</th>
                <th>Where it stands</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={r <- @reports} id={"my-report-#{r.id}"} class="align-top">
                <td>{r.id}</td>
                <td class="whitespace-nowrap">{Calendar.strftime(r.inserted_at, "%Y-%m-%d")}</td>
                <td>{DashboardLive.about(r)}</td>
                <td class="max-w-md">
                  <p class="report-text whitespace-pre-wrap break-words">{r.description}</p>
                </td>
                <td>
                  {status(r)}
                  <span :if={r.reply_note} class="block text-xs text-base-content/70">
                    {r.reply_note}
                  </span>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div :if={@pages > 1} class="flex justify-center items-center gap-2 mt-4">
          <.link :if={@page > 1} patch={page_path(@page - 1)} class="btn btn-sm">Newer</.link>
          <span id="my-reports-page" class="btn btn-sm btn-ghost">Page {@page} of {@pages}</span>
          <.link :if={@page < @pages} patch={page_path(@page + 1)} class="btn btn-sm">Older</.link>
        </div>
      </section>
    </div>
    """
  end

  defp page_path(1), do: ~p"/dashboard/bug-reports"
  defp page_path(page), do: ~p"/dashboard/bug-reports?#{%{page: page}}"

  defp status(%{status: "fixed", fixed_at: %DateTime{} = at}),
    do: "fixed on #{Calendar.strftime(at, "%Y-%m-%d")}"

  defp status(r), do: BugReport.status_text(r.status)
end
