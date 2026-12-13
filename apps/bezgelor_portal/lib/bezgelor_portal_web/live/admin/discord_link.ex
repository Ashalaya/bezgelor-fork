defmodule BezgelorPortalWeb.Admin.DiscordLink do
  @moduledoc """
  The Discord link of an account on the admin user and character pages (docs/design/discord-link.md):
  the numeric Discord user id staff match a request on, the username at link time and the date, or
  "Not linked".
  """
  use Phoenix.Component

  attr :account, :map, required: true

  def status(assigns) do
    ~H"""
    <span id="discord-link-status" class="font-medium">
      <%= if @account.discord_id do %>
        <span class="font-mono select-all" title="Discord user id">{@account.discord_id}</span>
        <span class="text-primary">{@account.discord_username}</span>
        <span :if={@account.discord_linked_at} class="text-base-content/60 text-sm">
          linked {Calendar.strftime(@account.discord_linked_at, "%Y-%m-%d %H:%M UTC")}
        </span>
        <span :if={@account.discord_badge_hidden} class="badge badge-ghost badge-sm">role hidden</span>
      <% else %>
        <span class="text-base-content/70">Not linked</span>
      <% end %>
    </span>
    """
  end
end
