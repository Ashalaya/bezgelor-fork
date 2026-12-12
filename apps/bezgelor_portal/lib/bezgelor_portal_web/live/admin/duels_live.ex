defmodule BezgelorPortalWeb.Admin.DuelsLive do
  @moduledoc """
  Admin LiveView for duels (`BezgelorWorld.Zone.Duels`): duels in progress in
  every zone instance, with a GM action to end one (cancelled for both,
  audit-logged); win/loss standings per character; and the most recent
  finished duels (`BezgelorDb.Duels`). Refreshes every 5 s.
  """
  use BezgelorPortalWeb, :live_view

  import BezgelorPortalWeb.DuelComponents

  alias BezgelorDb.{Authorization, Duels}
  alias BezgelorWorld.Portal

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: :timer.send_interval(5_000, self(), :refresh)

    can_end? = Authorization.has_permission?(socket.assigns.current_account, "characters.manage_duels")

    {:ok, socket |> assign(page_title: "Duels", can_end?: can_end?) |> refresh(),
     layout: {BezgelorPortalWeb.Layouts, :admin}}
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, refresh(socket)}

  defp refresh(socket) do
    assign(socket,
      active: Portal.list_active_duels(),
      standings: Duels.standings(25),
      recent: Duels.recent(50)
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <div>
        <h1 class="text-2xl font-bold">Duels</h1>
        <p class="text-base-content/70">
          Player duels: challenge, 5 s countdown, fight to 1 HP inside 50 units of the flag.
        </p>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">In progress</h2>
          <p :if={@active == []} class="text-base-content/50">No duels in progress</p>
          <table :if={@active != []} id="active-duels" class="table table-sm">
            <thead>
              <tr>
                <th>Challenger</th>
                <th>Opponent</th>
                <th>Phase</th>
                <th>World</th>
                <th>For</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={d <- @active}>
                <td><a href={"/admin/characters/#{d.challenger_id}"} class="link link-hover">{d.challenger}</a></td>
                <td><a href={"/admin/characters/#{d.opponent_id}"} class="link link-hover">{d.opponent}</a></td>
                <td><span class="badge badge-sm">{phase(d.phase)}</span></td>
                <td>{d.zone_id}/{d.instance_id}</td>
                <td>{d.seconds} s</td>
                <td>
                  <button
                    :if={@can_end?}
                    type="button"
                    class="btn btn-ghost btn-xs text-error"
                    phx-click="end_duel"
                    phx-value-zone={d.zone_id}
                    phx-value-instance={d.instance_id}
                    phx-value-duel={d.id}
                    data-confirm={"End #{d.challenger} vs #{d.opponent}? (cancelled, no winner)"}
                  >
                    End duel
                  </button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <div class="grid grid-cols-1 lg:grid-cols-3 gap-6">
        <div class="card bg-base-100 shadow">
          <div class="card-body">
            <h2 class="card-title">Standings</h2>
            <p :if={@standings == []} class="text-base-content/50">No duels yet</p>
            <table :if={@standings != []} id="duel-standings" class="table table-sm">
              <thead>
                <tr>
                  <th>Character</th>
                  <th>Won</th>
                  <th>Lost</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={s <- @standings}>
                  <td><a href={"/admin/characters/#{s.character_id}"} class="link link-hover">{s.name}</a></td>
                  <td>{s.wins}</td>
                  <td>{s.losses}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>

        <div class="card bg-base-100 shadow lg:col-span-2">
          <div class="card-body">
            <h2 class="card-title">Recent duels</h2>
            <.duel_history duels={@recent} link_base="/admin/characters" />
          </div>
        </div>
      </div>
    </div>
    """
  end

  @impl true
  def handle_event("end_duel", %{"zone" => zone, "instance" => instance, "duel" => duel}, socket) do
    with {zone_id, ""} <- Integer.parse(zone),
         {instance_id, ""} <- Integer.parse(instance),
         {duel_id, ""} <- Integer.parse(duel),
         :ok <- Portal.end_duel(zone_id, instance_id, duel_id) do
      Authorization.log_action(socket.assigns.current_account, "duels.end", "duel", duel_id, %{
        zone_id: zone_id,
        instance_id: instance_id
      })

      {:noreply, socket |> put_flash(:info, "Duel ended") |> refresh()}
    else
      _ -> {:noreply, socket |> put_flash(:error, "That duel is already over") |> refresh()}
    end
  end

  defp phase(:requested), do: "Challenge pending"
  defp phase(:countdown), do: "Countdown"
  defp phase(:active), do: "Fighting"
  defp phase(other), do: to_string(other)
end
