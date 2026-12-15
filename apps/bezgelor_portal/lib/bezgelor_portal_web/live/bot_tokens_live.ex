defmodule BezgelorPortalWeb.BotTokensLive do
  @moduledoc """
  A person's bot programs: the tokens they sign in to Bot Link with (docs/design/bot-link.md), and how the bots they own do. A
  token is shown once, when it is made. Making one needs the permission `bots.run` (the Bot User role), checked again on
  every action; somebody without it can still revoke what they have.
  """
  use BezgelorPortalWeb, :live_view

  alias Bezgelor.Events.BotStats
  alias BezgelorDb.{Authorization, Bots, BotTokens}
  alias BezgelorPortal.GameData
  alias BezgelorPortalWeb.StreamCharts

  @ranges [
    {"day", {"Last 24 hours", 86_400, :hour}},
    {"week", {"Last 7 days", 7 * 86_400, :day}},
    {"month", {"Last 30 days", 30 * 86_400, :day}}
  ]

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      :timer.send_interval(5_000, :now)
      :timer.send_interval(60_000, :history)
    end

    {:ok,
     socket
     |> assign(page_title: "Bot Programs", new_token: nil, form: form(), error: nil, range: "day")
     |> refresh()}
  end

  defp form, do: to_form(%{"name" => ""}, as: :token)

  defp refresh(socket) do
    account = socket.assigns.current_account
    realm = BezgelorCore.Realm.id()
    bots = Bots.list(account.id, realm)
    {_, {_, seconds, unit}} = List.keyfind!(@ranges, socket.assigns.range, 0)
    from = DateTime.add(DateTime.utc_now(), -seconds)
    stats = BotStats.summary(Enum.map(bots, & &1.character_id), from, unit)
    hunted = by_name(stats.hunted)

    assign(socket,
      allowed?: allowed?(socket),
      tokens: BotTokens.list(account.id, realm),
      bots: bots,
      stats: stats,
      hunted: hunted,
      highlights: highlights(bots, stats, hunted, socket.assigns.range),
      now: DateTime.utc_now()
    )
    |> live()
  end

  # Several creatures of the game data share a name: one bar for each name.
  defp by_name(hunted) do
    hunted
    |> Enum.group_by(fn {id, _} -> BezgelorData.Names.name(:creature, id) end, &elem(&1, 1))
    |> Enum.map(fn {name, kills} -> {name, Enum.sum(kills)} end)
    |> Enum.sort_by(&{-elem(&1, 1), &1})
  end

  defp live(socket) do
    mine = MapSet.new(socket.assigns.bots, & &1.character_id)
    online = with(%{online: all} <- BezgelorBots.status(), do: all) || []

    assign(socket,
      online: for(b <- online, b.character_id in mine, into: %{}, do: {b.character_id, b})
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

      <.bots :if={@bots != []} {assigns} />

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
    </div>
    """
  end

  # What the bots do now, and what they did in the time chosen.
  defp bots(assigns) do
    ~H"""
    <div class="flex flex-wrap items-end justify-between gap-3">
      <h2 class="text-xl font-semibold">Your bots</h2>
      <form method="post" id="range" phx-change="range">
        <select name="range" class="select select-bordered select-sm" aria-label="Time shown">
          <option :for={{key, {label, _, _}} <- ranges()} value={key} selected={@range == key}>
            {label}
          </option>
        </select>
      </form>
    </div>

    <div id="totals" class="stats stats-vertical lg:stats-horizontal shadow w-full">
      <div class="stat">
        <div class="stat-title">In the world</div>
        <div class="stat-value">{map_size(@online)} of {length(@bots)}</div>
      </div>
      <div
        :for={
          {title, field} <- [
            {"Kills", :kills},
            {"Deaths", :deaths},
            {"Quests", :quests},
            {"Levels gained", :levels}
          ]
        }
        class="stat"
      >
        <div class="stat-title">{title}</div>
        <div class="stat-value">{StreamCharts.short(total(@stats, field))}</div>
      </div>
      <div class="stat">
        <div class="stat-title">Time played</div>
        <div class="stat-value">{GameData.format_play_time(total(@stats, :played_s))}</div>
        <div class="stat-desc">Finished visits only</div>
      </div>
    </div>

    <p :if={@highlights != []} id="highlights" class="alert">{Enum.join(@highlights, " ")}</p>

    <div class="card bg-base-100 shadow">
      <div class="card-body overflow-x-auto">
        <table id="bots" class="table table-sm">
          <thead>
            <tr>
              <th>Name</th>
              <th>Level</th>
              <th>Now</th>
              <th>Its program says</th>
              <th class="text-right">Kills</th>
              <th class="text-right">Deaths</th>
              <th class="text-right">Quests</th>
              <th class="text-right">Damage</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={bot <- @bots} id={"bot-#{bot.character_id}"}>
              <td>{bot.character.name}</td>
              <td>{level(bot, @online)}</td>
              <td>{now_doing(@online[bot.character_id])}</td>
              <td class="max-w-xs truncate">
                {@online[bot.character_id] && @online[bot.character_id].note}
              </td>
              <td :for={field <- [:kills, :deaths, :quests, :damage]} class="text-right font-mono">
                {StreamCharts.short(get_in(@stats.bots, [bot.character_id, field]) || 0)}
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <div class="grid grid-cols-1 xl:grid-cols-2 gap-4">
      <StreamCharts.line
        id="kills"
        title={"Kills per #{unit(@range)}"}
        points={points(@stats, :kills, @range)}
      />
      <StreamCharts.line
        id="quests"
        title={"Quests finished per #{unit(@range)}"}
        points={points(@stats, :quests, @range)}
      />
      <StreamCharts.bars id="level-race" title="Level race" rows={race(@bots, &level(&1, @online))} />
      <StreamCharts.bars
        id="top-hunters"
        title="Top hunters (kills)"
        rows={race(@bots, &@stats.bots[&1.character_id].kills)}
      />
      <StreamCharts.bars id="hunted" title="Most hunted creatures" rows={@hunted} />
      <StreamCharts.line
        id="deaths"
        title={"Deaths per #{unit(@range)}"}
        points={points(@stats, :deaths, @range)}
      />
    </div>
    """
  end

  defp ranges, do: @ranges
  defp unit(range), do: @ranges |> List.keyfind!(range, 0) |> elem(1) |> elem(2)

  defp points(stats, field, range) do
    format = if unit(range) == :hour, do: "%H:00 UTC", else: "%m-%d"
    for s <- stats.series, do: {Calendar.strftime(s.at, format), s[field]}
  end

  defp race(bots, value) do
    bots
    |> Enum.map(&{&1.character.name, value.(&1)})
    |> Enum.sort_by(&{-elem(&1, 1), &1})
    |> Enum.take(20)
  end

  defp total(stats, field), do: stats.bots |> Enum.map(fn {_, b} -> b[field] end) |> Enum.sum()

  # The world knows a level before it is saved.
  defp level(bot, online),
    do: if(now = online[bot.character_id], do: now.level, else: bot.character.level)

  defp now_doing(nil), do: "not in the world"
  defp now_doing(bot), do: "#{bot.doing}, for #{GameData.format_play_time(bot.online_s)}"

  defp highlights(bots, stats, hunted, range) do
    names = Map.new(bots, &{&1.character_id, &1.character.name})

    {id, best} =
      Enum.max_by(stats.bots, fn {id, b} -> {b.kills, -id} end, fn -> {nil, %{kills: 0}} end)

    peak = Enum.max_by(stats.series, & &1.kills, fn -> %{kills: 0} end)
    deaths = total(stats, :deaths)

    [
      best.kills > 0 && "#{names[id]} leads the hunt with #{best.kills} kills.",
      peak.kills > 0 && "Busiest #{unit(range)}: #{peak.kills} kills.",
      deaths > 0 && "#{Float.round(total(stats, :kills) / deaths, 1)} kills for each death.",
      match?([_ | _], hunted) &&
        "Creatures called #{hunted |> hd() |> elem(0)} have the most to fear."
    ]
    |> Enum.filter(& &1)
  end

  @impl true
  def handle_info(:now, socket), do: {:noreply, live(socket)}
  def handle_info(:history, socket), do: {:noreply, refresh(socket)}

  @impl true
  def handle_event("range", %{"range" => range}, socket) do
    range = if List.keymember?(@ranges, range, 0), do: range, else: socket.assigns.range
    {:noreply, socket |> assign(range: range) |> refresh()}
  end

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
