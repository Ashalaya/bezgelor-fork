defmodule BezgelorPortalWeb.Admin.IdeasLive do
  @moduledoc """
  Players' suggestions (`/c idea`) for staff: newest first, 50 a page, filtered by status
  (`ideas.view`). Changing a status needs `ideas.review` and is audited (`ideas.set_status`).
  Players are not shown the status. docs/design/player-commands.md.
  """
  use BezgelorPortalWeb, :live_view

  alias BezgelorCore.Realm
  alias BezgelorDb.{Authorization, PlayerIdeas}
  alias BezgelorDb.Schema.PlayerIdea

  @review "ideas.review"

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Player ideas",
       statuses: PlayerIdea.statuses(),
       can_review: can_review?(socket)
     ), layout: {BezgelorPortalWeb.Layouts, :admin}}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    status = if params["status"] in PlayerIdea.statuses(), do: params["status"]
    {:noreply, socket |> assign(status: status, page: page_number(params["page"])) |> load()}
  end

  @impl true
  def handle_event("filter", %{"status" => status}, socket),
    do: {:noreply, push_patch(socket, to: ideas_path(status, 1))}

  def handle_event("set_status", %{"idea_id" => id, "status" => status}, socket) do
    # Asked again here: the role may have changed since the page was opened.
    with true <- can_review?(socket),
         {int, ""} <- Integer.parse(id),
         %PlayerIdea{} = idea <- PlayerIdeas.get(int),
         {:ok, updated} <- PlayerIdeas.set_status(idea, status) do
      if updated.status != idea.status do
        Authorization.log_action(
          socket.assigns.current_account,
          "ideas.set_status",
          "player_idea",
          idea.id,
          %{from: idea.status, to: updated.status}
        )
      end

      {:noreply, load(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, "The status was not changed")}
    end
  end

  defp can_review?(socket),
    do: Authorization.has_permission?(socket.assigns.current_account, @review)

  defp page_number(text) when is_binary(text) do
    case Integer.parse(text) do
      {n, ""} when n >= 1 -> n
      _ -> 1
    end
  end

  defp page_number(_), do: 1

  defp load(socket) do
    %{status: status, page: page} = socket.assigns
    per_page = PlayerIdeas.per_page_max()
    pages = max(div(PlayerIdeas.count(status) + per_page - 1, per_page), 1)
    page = min(page, pages)

    assign(socket,
      page: page,
      pages: pages,
      ideas: PlayerIdeas.page_all(status, page, per_page),
      counts: PlayerIdeas.status_counts()
    )
  end

  defp ideas_path(status, page) do
    params =
      Enum.reject([status: status, page: page], fn {_, v} -> v in [nil, "", 1] end)

    ~p"/admin/ideas?#{params}"
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-4">
      <div>
        <h1 class="text-2xl font-bold">Player ideas</h1>
        <p class="text-base-content/70">
          Suggestions players sent with <SiteComponents.game_command>/c idea</SiteComponents.game_command>.
          Players see their own words, not the status.
        </p>
      </div>

      <div class="flex gap-2 flex-wrap text-sm" id="idea-counts">
        <span :for={s <- @statuses} class="badge badge-ghost">{s}: {Map.get(@counts, s, 0)}</span>
      </div>

      <form method="post" id="idea-filter" phx-change="filter">
        <select name="status" class="select select-bordered select-sm">
          <option value="">Any status</option>
          <option :for={s <- @statuses} value={s} selected={@status == s}>{s}</option>
        </select>
      </form>

      <div class="overflow-x-auto">
        <table class="table table-sm" id="ideas">
          <thead>
            <tr>
              <th>#</th>
              <th>When</th>
              <th>Status</th>
              <th>Idea</th>
              <th>Character</th>
              <th>Where</th>
              <th>Server and build</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={i <- @ideas} id={"idea-#{i.id}"} class="align-top">
              <td>{i.id}</td>
              <td class="whitespace-nowrap">{Calendar.strftime(i.inserted_at, "%Y-%m-%d %H:%M")}</td>
              <td>
                <span :if={!@can_review} class="badge badge-sm">{i.status}</span>
                <form
                  :if={@can_review}
                  method="post"
                  id={"idea-status-#{i.id}"}
                  phx-change="set_status"
                >
                  <input type="hidden" name="idea_id" value={i.id} />
                  <select name="status" class="select select-bordered select-xs">
                    <option :for={s <- @statuses} value={s} selected={i.status == s}>{s}</option>
                  </select>
                </form>
              </td>
              <td class="max-w-md">
                <p class="whitespace-pre-wrap break-words">{i.text}</p>
              </td>
              <td>
                <a :if={i.character_id} href={"/admin/characters/#{i.character_id}"} class="link">
                  {i.character_name}
                </a>
                <span :if={!i.character_id}>{i.character_name}</span>
                <a href={"/admin/users/#{i.account_id}"} class="link text-xs block">
                  account {i.account_id}
                </a>
              </td>
              <td class="whitespace-nowrap">world {i.world_id}, zone {i.zone_id || "?"}</td>
              <td>{Realm.describe(i.realm_id)}, {i.server_build}</td>
            </tr>
          </tbody>
        </table>
        <p :if={@ideas == []} class="text-base-content/50 py-4">No ideas match.</p>
      </div>

      <div :if={@pages > 1} class="flex justify-center items-center gap-2">
        <.link :if={@page > 1} patch={ideas_path(@status, @page - 1)} class="btn btn-sm">Newer</.link>
        <span class="btn btn-sm btn-ghost">Page {@page} of {@pages}</span>
        <.link :if={@page < @pages} patch={ideas_path(@status, @page + 1)} class="btn btn-sm">
          Older
        </.link>
      </div>
    </div>
    """
  end
end
