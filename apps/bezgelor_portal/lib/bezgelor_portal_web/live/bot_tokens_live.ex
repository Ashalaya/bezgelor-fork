defmodule BezgelorPortalWeb.BotTokensLive do
  @moduledoc """
  A person's bot programs: the tokens they sign in to Bot Link with (docs/design/bot-link.md), and the bots they own. A
  token is shown once, when it is made. Making one needs the permission `bots.run` (the Bot User role), checked again on
  every action; somebody without it can still revoke what they have.
  """
  use BezgelorPortalWeb, :live_view

  alias BezgelorDb.{Authorization, BotTokens, Bots}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Bot Programs", new_token: nil, form: form(), error: nil)
     |> refresh()}
  end

  defp form, do: to_form(%{"name" => ""}, as: :token)

  defp refresh(socket) do
    account = socket.assigns.current_account
    realm = BezgelorCore.Realm.id()

    assign(socket,
      allowed?: allowed?(socket),
      tokens: BotTokens.list(account.id, realm),
      bots: Bots.list(account.id, realm),
      now: DateTime.utc_now()
    )
  end

  defp allowed?(socket),
    do: Authorization.has_permission?(socket.assigns.current_account, "bots.run")

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto space-y-6">
      <nav class="breadcrumbs text-sm">
        <ul>
          <li><.link navigate={~p"/dashboard"}>Dashboard</.link></li>
          <li><.link navigate={~p"/settings"}>Settings</.link></li>
          <li>Bot Programs</li>
        </ul>
      </nav>

      <div>
        <h1 class="text-2xl font-bold">Bot Programs</h1>
        <p class="text-base-content/70">
          A program you write or run can play bots of yours on this server. Each program signs in with a token made here.
        </p>
      </div>

      <div :if={!@allowed?} id="not-allowed" class="alert">
        Your account may not run bots. Ask the server's staff for the Bot User role.
      </div>

      <div :if={@new_token} id="new-token" class="alert alert-warning flex-col items-start">
        <p class="font-semibold">Copy this token now. It is not shown again.</p>
        <code class="select-all break-all">{@new_token}</code>
        <p class="text-sm">
          Whoever has it can run your bots. Keep it out of code you publish; revoke it here if it gets out.
        </p>
      </div>

      <div :if={@allowed?} class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">New token</h2>
          <.form
            for={@form}
            id="new-token-form"
            method="post"
            phx-submit="issue"
            class="flex flex-wrap gap-4 items-end"
          >
            <.input field={@form[:name]} type="text" label="Program" maxlength="60" required />
            <button type="submit" class="btn btn-primary mb-2">Make a token</button>
          </.form>
          <p class="text-sm text-base-content/70">A token works for {BotTokens.days()} days.</p>
          <p :if={@error} id="token-error" class="text-error">{@error}</p>
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Your tokens</h2>
          <p :if={@tokens == []} class="text-base-content/50">No tokens yet</p>
          <div :if={@tokens != []} class="overflow-x-auto">
            <table id="tokens" class="table table-sm">
              <thead>
                <tr>
                  <th>Program</th>
                  <th>Made</th>
                  <th>Last used</th>
                  <th>State</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={token <- @tokens} id={"token-#{token.id}"}>
                  <td>{token.name}</td>
                  <td>{day(token.inserted_at)}</td>
                  <td>{if token.last_used_at, do: time(token.last_used_at), else: "never"}</td>
                  <td>{state(token, @now)}</td>
                  <td class="text-right">
                    <button
                      :if={@allowed? and token.revoked_at == nil}
                      type="button"
                      class="btn btn-ghost btn-xs"
                      phx-click="renew"
                      phx-value-id={token.id}
                    >
                      Renew for {BotTokens.days()} days
                    </button>
                    <button
                      :if={token.revoked_at == nil}
                      type="button"
                      class="btn btn-ghost btn-xs text-error"
                      phx-click="revoke"
                      phx-value-id={token.id}
                      data-confirm={"Revoke the token of #{token.name}? Its bots leave the world at once."}
                    >
                      Revoke
                    </button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Your bots</h2>
          <p :if={@bots == []} class="text-base-content/50">None yet: your program makes them.</p>
          <table :if={@bots != []} id="bots" class="table table-sm">
            <thead>
              <tr>
                <th>Name</th>
                <th>Level</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={bot <- @bots}>
                <td>{BezgelorDb.BotNames.label(bot.character.name)}</td>
                <td>{bot.character.level}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </div>
    """
  end

  @impl true
  def handle_event("issue", %{"token" => %{"name" => name}}, socket) do
    with true <- allowed?(socket),
         {:ok, _row, token} <-
           BotTokens.issue(socket.assigns.current_account.id, BezgelorCore.Realm.id(), name) do
      {:noreply, socket |> assign(new_token: token, error: nil, form: form()) |> refresh()}
    else
      false -> {:noreply, socket |> assign(error: "Your account may not run bots.") |> refresh()}
      {:error, reason} -> {:noreply, assign(socket, error: message(reason))}
    end
  end

  def handle_event("renew", %{"id" => id}, socket) do
    with true <- allowed?(socket),
         {id, ""} <- Integer.parse(id),
         {:ok, _} <- BotTokens.renew(socket.assigns.current_account.id, id) do
      {:noreply, socket |> put_flash(:info, "Token renewed") |> refresh()}
    else
      _ -> {:noreply, socket |> put_flash(:error, "That token cannot be renewed") |> refresh()}
    end
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    with {id, ""} <- Integer.parse(id),
         {:ok, _} <- BotTokens.revoke(socket.assigns.current_account.id, id) do
      {:noreply,
       socket |> assign(new_token: nil) |> put_flash(:info, "Token revoked") |> refresh()}
    else
      _ -> {:noreply, socket |> put_flash(:error, "That token is gone already") |> refresh()}
    end
  end

  defp message(:invalid_name), do: "Give the program a name of at most 60 characters."

  defp message(:too_many_tokens),
    do: "You have as many working tokens as one person may have. Revoke one first."

  defp state(%{revoked_at: %DateTime{}}, _now), do: "Revoked"

  defp state(token, now) do
    if DateTime.after?(token.expires_at, now),
      do: "Works until #{day(token.expires_at)}",
      else: "Expired #{day(token.expires_at)}"
  end

  defp day(at), do: Calendar.strftime(at, "%Y-%m-%d")
  defp time(at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
end
