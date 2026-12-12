defmodule BezgelorPortalWeb.MyIdeasTable do
  @moduledoc """
  The table of a player's own ideas, shared by the dashboard and `/dashboard/ideas`. It shows the
  date, the character and the words; the status is for staff. A column is one line of `columns/0`.
  """
  use Phoenix.Component

  attr :ideas, :list, required: true
  attr :full, :boolean, default: false, doc: "the whole text rather than one line"

  def my_ideas_table(assigns) do
    assigns = assign(assigns, columns: columns())

    ~H"""
    <table class="table table-sm bg-base-100">
      <thead>
        <tr>
          <th :for={{label, _, _} <- @columns}>{label}</th>
          <th>What you wrote</th>
        </tr>
      </thead>
      <tbody>
        <tr :for={idea <- @ideas} id={"my-idea-#{idea.id}"} class="align-top">
          <td :for={{_, class, value} <- @columns} class={class}>{value.(idea)}</td>
          <td class={if @full, do: "max-w-xl", else: "max-w-sm truncate"}>
            <p :if={@full} class="whitespace-pre-wrap break-words">{idea.text}</p>
            <span :if={!@full}>{idea.text}</span>
          </td>
        </tr>
      </tbody>
    </table>
    """
  end

  # {heading, cell class, value}, before the words.
  defp columns do
    [
      {"Sent", "whitespace-nowrap", &Calendar.strftime(&1.inserted_at, "%Y-%m-%d")},
      {"Character", "whitespace-nowrap", & &1.character_name}
    ]
  end
end
