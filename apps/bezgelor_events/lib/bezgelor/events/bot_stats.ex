defmodule Bezgelor.Events.BotStats do
  @moduledoc """
  What player bots did, from the event stream: for their owner's page (`/settings/bots`) and the staff page. A bot is a
  character like any other, so its kills, deaths, quests and levels are there already; nothing is counted twice.

  Every function takes the character ids; whose they are is the caller's to check (`BezgelorDb.Bots.list/2`).
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias Bezgelor.Events.Schema.{GameEvent, Rollup}

  @counted %{
    "combat.kill" => :kills,
    "combat.death" => :deaths,
    "quest.completed" => :quests,
    "character.level_up" => :levels
  }
  @none %{kills: 0, deaths: 0, quests: 0, levels: 0, damage: 0, played_s: 0}

  @doc """
  Over the time since `from`:

  - `bots`: `%{character id => %{kills, deaths, quests, levels, damage, played_s}}`, every id given. `played_s` has
    finished sessions only: the stream learns how long a session was when it ends.
  - `series`: the same counts for all of them together in each `:hour` or `:day`, oldest first, the empty ones included.
  - `hunted`: the creatures killed most, `[{creature id, kills}]`, at most ten.
  """
  @spec summary([integer()], DateTime.t(), :hour | :day) :: %{
          bots: map(),
          series: [map()],
          hunted: list()
        }
  def summary(ids, from, unit, to \\ DateTime.utc_now())

  def summary([], from, unit, to),
    do: %{bots: %{}, series: series([], from, to, unit), hunted: []}

  def summary(ids, from, unit, to) when unit in [:hour, :day] do
    rows = counts(ids, from, to, unit)
    start = Map.new(ids, &{&1, @none})

    bots =
      rows
      |> Enum.reduce(start, fn r, bots ->
        update_in(bots[r.id][@counted[r.type]], &(&1 + r.count))
      end)
      |> put(:damage, damage(ids, from, to))
      |> put(:played_s, played(ids, from, to))

    %{bots: bots, series: series(rows, from, to, unit), hunted: hunted(ids, from, to)}
  end

  defp put(bots, field, values),
    do: Enum.reduce(values, bots, fn {id, n}, bots -> put_in(bots[id][field], n) end)

  defp events(ids, from, to),
    do:
      from(e in GameEvent,
        where: e.character_id in ^ids and e.occurred_at >= ^from and e.occurred_at < ^to
      )

  defp counts(ids, from, to, unit) do
    unit = Atom.to_string(unit)

    from(
      e in subquery(
        events(ids, from, to)
        |> where([e], e.type in ^Map.keys(@counted))
        |> at(unit)
      ),
      group_by: [e.id, e.type, e.at],
      select: %{id: e.id, type: e.type, at: e.at, count: count()}
    )
    |> Repo.all()
  end

  defp at(query, unit) do
    select(query, [e], %{
      id: e.character_id,
      type: e.type,
      at: type(fragment("date_trunc(?, ?)", ^unit, e.occurred_at), :naive_datetime)
    })
  end

  defp series(rows, from, to, unit) do
    by = Enum.group_by(rows, &NaiveDateTime.to_iso8601(&1.at))
    step = if unit == :hour, do: 3_600, else: 86_400
    first = floor_to(from, step)

    for s <- Stream.iterate(first, &(&1 + step)) |> Enum.take_while(&(&1 < DateTime.to_unix(to))) do
      at = DateTime.from_unix!(s)
      rows = Map.get(by, at |> DateTime.to_naive() |> NaiveDateTime.to_iso8601(), [])
      count = fn type -> for(%{type: ^type, count: n} <- rows, do: n) |> Enum.sum() end
      for {type, name} <- @counted, into: %{at: at}, do: {name, count.(type)}
    end
  end

  defp floor_to(at, step), do: at |> DateTime.to_unix() |> then(&(&1 - Integer.mod(&1, step)))

  defp damage(ids, from, to) do
    keys = Enum.map(ids, &Integer.to_string/1)

    from(r in Rollup,
      where: r.scope == "character" and r.scope_key in ^keys and r.type == "combat.damage_dealt",
      where: r.minute >= ^from and r.minute < ^to,
      group_by: r.scope_key,
      select: {r.scope_key, sum(r.sum)}
    )
    |> Repo.all()
    |> Enum.map(fn {key, sum} -> {String.to_integer(key), round(sum || 0)} end)
  end

  defp played(ids, from, to) do
    events(ids, from, to)
    |> where([e], e.type == "session.logout")
    |> group_by([e], e.character_id)
    |> select(
      [e],
      {e.character_id,
       type(sum(fragment("coalesce((?->>'played_s')::bigint, 0)", e.data)), :integer)}
    )
    |> Repo.all()
  end

  defp hunted(ids, from, to) do
    events(ids, from, to)
    |> where([e], e.type == "combat.kill" and not is_nil(e.subject_id))
    |> group_by([e], e.subject_id)
    |> order_by([e], desc: count(), asc: e.subject_id)
    |> limit(10)
    |> select([e], {e.subject_id, count()})
    |> Repo.all()
  end
end
