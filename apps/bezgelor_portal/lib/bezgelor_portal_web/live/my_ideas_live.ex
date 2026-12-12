defmodule BezgelorPortalWeb.MyIdeasLive do
  @moduledoc """
  All of the signed-in account's own ideas (`/c idea`), newest first, a page of
  `BezgelorDb.PlayerIdeas.per_page_max/0` at a time, each with the whole text. The dashboard shows
  the ten newest and links here.

  Only the session's account is ever read: no parameter names an account or an idea, and staff
  roles get nothing more here (staff read every idea at `/admin/ideas`).
  """
  use BezgelorPortalWeb, :live_view

  import BezgelorPortalWeb.MyIdeasTable

  alias BezgelorDb.PlayerIdeas

  def mount(_params, _session, socket) do
    total = PlayerIdeas.count_for_account(socket.assigns.current_account.id)
    {:ok, assign(socket, page_title: "My ideas", total: total)}
  end

  def handle_params(params, _uri, socket) do
    per_page = PlayerIdeas.per_page_max()
    pages = max(div(socket.assigns.total + per_page - 1, per_page), 1)
    page = params |> Map.get("page") |> page_number() |> min(pages)
    ideas = PlayerIdeas.page_for_account(socket.assigns.current_account.id, page, per_page)

    {:noreply, assign(socket, ideas: ideas, page: page, pages: pages)}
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

      <section class="mt-2" id="my-ideas">
        <h1 class="text-2xl font-bold mb-1">My ideas</h1>
        <p class="text-base-content/70 text-sm mb-3">
          Every suggestion you sent in the game with <SiteComponents.game_command>/c idea</SiteComponents.game_command>, newest first. You have sent
          <span id="my-ideas-total">{@total}</span> {if @total == 1, do: "idea", else: "ideas"}.
        </p>
        <p :if={@ideas == []} class="text-base-content/50">
          You have not sent any ideas. In the game, type
          <SiteComponents.game_command>/c idea</SiteComponents.game_command>
          and your idea in the chat window.
        </p>
        <div :if={@ideas != []} class="overflow-x-auto">
          <.my_ideas_table ideas={@ideas} full />
        </div>

        <div :if={@pages > 1} class="flex justify-center items-center gap-2 mt-4">
          <.link :if={@page > 1} patch={page_path(@page - 1)} class="btn btn-sm">Newer</.link>
          <span class="btn btn-sm btn-ghost">Page {@page} of {@pages}</span>
          <.link :if={@page < @pages} patch={page_path(@page + 1)} class="btn btn-sm">Older</.link>
        </div>
      </section>
    </div>
    """
  end

  defp page_path(1), do: ~p"/dashboard/ideas"
  defp page_path(page), do: ~p"/dashboard/ideas?#{%{page: page}}"
end
