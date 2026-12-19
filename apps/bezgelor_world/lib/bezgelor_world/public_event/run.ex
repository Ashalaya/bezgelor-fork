defmodule BezgelorWorld.PublicEvent.Run do
  @moduledoc """
  A public event that draws its run: the steps of its `sequence` are grouped into the stations a run
  picks among (`stations`), and each entry draws some of them, in a random order, before a fixed
  finale (`main_event`).

  The SuperMall in the Sky (world 3094, public event 679) is the event this is built for. Retail ran
  five different random mini-events, the mall's stations, and then its Main Event; the client tables
  give the sixteen steps the stations are made of but not which five a run played. The definition's
  `run` section says it (data, so later stations join by data alone):

      "run": {
        "draw": 5,
        "stations": [[[4574], [4476]], [[4537]], ...],
        "opening": [[4388]],
        "main_event": [[4578], [4577]],
        "main_event_objective": 4577,
        "main_event_data": "designed_live_event_stages.json",
        "redraw": true,
        "reward": {"currency": 9, "station": 10, "main_event": 25, "period": "daily"}
      }

  A station is a list of steps: a group of `sequence` steps that belongs together (the Deals step and
  its sub-step, the Doorbuster and the four presents). A run draws `draw` different stations with a
  generator started from its seed, so the same seed gives the same run (tests, a replay) and every
  station of the pool can come up. The `sequence` a drawn run plays is `opening`, then the stations
  in their drawn order, then `main_event`. A drawn run's `run.stations` are the stations it drew (the
  whole pool is kept in `run.pool`), so the run pays for, and counts, what it plays.

  ## The pay

  `reward/5` says what a completed step pays (`run.reward` holds the amounts and the period): the
  station's amount when a station's last step succeeds, the Main Event's for its completing step, and
  nothing else (a station's optional objectives pay nothing, and so does a failed one). What is kept
  is the station's id, so a station of many steps pays once. A station is paid at most once a day per
  character and per station, the day turning over with the dailies (10:00 UTC,
  `BezgelorWorld.Quest.QuestLog.next_reset/2`). What was paid today is kept by the character
  (`BezgelorDb.RunRewards`), so a relog does not pay twice. The amounts go through the ordinary
  character-currency path, the player seeing the usual currency-gain feedback.
  """

  alias BezgelorData.LiveEventStages

  # The period the paid-today store keeps (`BezgelorDb.RunRewards`): the daily quest day.
  @period "daily"
  @random_key 0x5_7A_12

  @type drawn :: %{
          seed: non_neg_integer(),
          stations: [[non_neg_integer()]],
          sequence: [[non_neg_integer()]]
        }

  # -- the draw ---------------------------------------------------------------------

  @doc """
  Draw a run of `definition`'s stations with seed `seed`: `%{seed, stations, sequence}`, where
  `stations` are the station groups drawn (each a list of steps), in the order the run plays them,
  and `sequence` is the sequence the event plays (opening, the stations, the Main Event).

  The drawn definition's `run.stations` are the drawn stations, so what the run counts and pays for
  is what it drew; the whole pool stays in `run.pool` (drawing it again draws from there).
  """
  @spec draw(map(), non_neg_integer()) :: drawn()
  def draw(definition, seed) when is_integer(seed) do
    run = Map.get(definition, :run) || %{}
    count = Map.get(run, :draw) || length(pool(definition)) || 0

    stations =
      definition
      |> pool()
      |> pick(count, seed)
      |> Enum.map(fn group -> Enum.map(group, &List.wrap/1) end)

    definition
    |> put_in([Access.key(:run, %{}), :stations], stations)
    |> Map.merge(%{
      seed: seed,
      stations: stations,
      sequence: opening(run) ++ Enum.map(stations, &List.flatten/1) ++ main_event(run)
    })
  end

  @doc """
  The station groups a run draws among: the whole pool of the definition's `run.stations`
  (`run.pool` once a run has been drawn from it), each a list of steps.
  """
  @spec pool(map()) :: [[non_neg_integer()]]
  def pool(definition) do
    run = Map.get(definition, :run) || %{}

    (Map.get(run, :pool) || Map.get(run, :stations) || [])
    |> Enum.map(&List.flatten/1)
  end

  @doc """
  Draw a run after another one has been played (`redraw`): the seed is worked forward from the seed
  of the run that ended and from how many runs came before it (`plays`), so the next entry plays a
  different set of stations rather than the same one again.
  """
  @spec draw_again(map(), drawn(), non_neg_integer()) :: drawn()
  def draw_again(definition, %{seed: seed}, plays \\ 1) do
    draw(definition, hash(seed, {plays, :next_run}))
  end

  # `count` different entries of `pool`, in a random order, from a generator started at `seed`.
  defp pick(pool, count, seed) do
    pool = Enum.uniq(pool)
    count = min(count, length(pool))
    {picked, _rest} = shuffled(pool, seed) |> Enum.split(count)
    picked
  end

  # A Fisher-Yates shuffle from a generator of the seed (`:rand.seed_s/2`): the same seed gives the
  # same order, and nothing else in the caller's process uses it.
  defp shuffled(list, seed) do
    state = :rand.seed_s(:exsss, {seed, @random_key, 0})

    {shuffled, _state} = shuffle(list, state, [])
    shuffled
  end

  defp shuffle([], state, acc), do: {acc, state}

  defp shuffle(list, state, acc) do
    {index, state} = :rand.uniform_s(:erlang.length(list), state)
    {item, rest} = List.pop_at(list, index - 1)
    shuffle(rest, state, [item | acc])
  end

  @doc "The steps a run's opening plays, as the definition gives them."
  @spec opening(map()) :: [[non_neg_integer()]]
  def opening(run), do: Enum.map(Map.get(run || %{}, :opening, []), &List.wrap/1)

  @doc """
  The objective whose success completes a run's Main Event and pays for it (`run.main_event_objective`),
  or nil when the run names none.
  """
  @spec main_objective(map() | nil) :: non_neg_integer() | nil
  def main_objective(run), do: Map.get(run || %{}, :main_event_objective)

  @doc """
  The steps a run's Main Event plays, each a list of objective ids (the definition's `run.main_event`,
  flattened step by step).
  """
  @spec main_steps(map() | nil) :: [[non_neg_integer()]]
  def main_steps(run) do
    run
    |> Map.get(:main_event, [])
    |> Enum.map(&List.flatten/1)
  end

  @doc "The steps a run's Main Event plays, as the definition gives them."
  @spec main_event(map()) :: [[non_neg_integer()]]
  def main_event(run), do: Enum.map(Map.get(run || %{}, :main_event, []), &List.wrap/1)

  @doc "The steps of every station in the definition's pool."
  @spec station_steps(map()) :: [non_neg_integer()]
  def station_steps(definition),
    do:
      definition
      |> stations()
      |> Enum.flat_map(&List.flatten/1)

  @doc """
  The station groups the definition plays, each a list of steps (`run.stations`: the whole pool, or
  the stations a drawn run picked).
  """
  @spec stations(map()) :: [[non_neg_integer()]]
  def stations(definition) do
    definition
    |> Map.get(:run)
    |> then(&Map.get(&1 || %{}, :stations, []))
    |> Enum.map(&List.flatten/1)
  end

  @doc """
  The id a drawn station is known by: its first step (a station group's id in messages and tests).
  """
  @spec station_id(map(), [non_neg_integer()]) :: non_neg_integer() | nil
  def station_id(_definition, group), do: group |> List.flatten() |> List.first()

  @doc """
  The station group of the definition's pool that `step` belongs to, or nil. Its steps are in the
  order the run plays them, so the last of them is the step whose success completes the station.
  """
  @spec station_of(map(), non_neg_integer()) :: [non_neg_integer()] | nil
  def station_of(definition, step) do
    Enum.find(stations(definition), &(step in &1))
  end

  @doc """
  Whether `step` completing is the completion of a station (it is a station's last step) or of the
  Main Event (it is `run.main_event_objective`): the moments a run pays for. A step in the middle of
  a station is not one, so a station of many steps pays once, when it is done.
  """
  @spec completes?(map(), non_neg_integer()) :: boolean()
  def completes?(definition, step) do
    case station_of(definition, step) do
      nil -> step == main_objective(Map.get(definition, :run))
      group -> List.last(group) == step
    end
  end

  @doc """
  The steps `run.main_event` names as its stages, read from the event's stage data
  (`main_event_data` in the 679 definition, `BezgelorData.LiveEventStages`).
  """
  @spec stages(map(), non_neg_integer()) :: [map()]
  def stages(definition, event_id) do
    case get_in(definition, [:run, :main_event_data]) do
      nil -> []
      _file -> LiveEventStages.stages(event_id)
    end
  end

  @doc """
  The line the announcer says as the Main Event stage counting `objective` opens (a LocalizedText
  id, `LiveEventStages.line/2`), or nil.
  """
  @spec stage_line(map(), non_neg_integer(), non_neg_integer()) :: non_neg_integer() | nil
  def stage_line(definition, event_id, objective) do
    case get_in(definition, [:run, :main_event_data]) do
      nil -> nil
      _file -> LiveEventStages.line(event_id, objective)
    end
  end

  @doc """
  The line the announcer says as the run's showroom gather opens (a LocalizedText id,
  `LiveEventStages.gather_line/1`), or nil.
  """
  @spec gather_line(map(), non_neg_integer()) :: non_neg_integer() | nil
  def gather_line(definition, event_id) do
    case get_in(definition, [:run, :main_event_data]) do
      nil -> nil
      _file -> LiveEventStages.gather_line(event_id)
    end
  end

  @doc """
  The run's Main Event as `%{steps, gather, objective, stages}`: the sequence steps it plays, the
  showroom gather before it and its completing objective, and the stages (the stage data's, when the
  definition names a `main_event_data`).
  """
  @spec main_event_section(map(), non_neg_integer() | nil) :: map()
  def main_event_section(definition, event_id \\ nil) do
    steps = Map.get(definition, :run) |> main_event()
    stages = if event_id, do: stages(definition, event_id), else: []
    objectives = Enum.map(stages, & &1.objective)
    flat = List.flatten(steps)

    %{
      steps: steps,
      gather: List.first(flat),
      objective: main_objective(Map.get(definition, :run)),
      stages: stages,
      stage_objectives: objectives
    }
  end

  @doc """
  The reward a step of the run pays a character at `now`, as `PlayerQuests.reward/2` actions:
  `{:currency, currency_type, amount}` once, `{:ok, []}` when it pays nothing, `:none` when the
  definition has no run or no reward.

  It pays for a **station**, not for a step: the amount is the station's, it is paid when the
  station's last step succeeds, and what is kept is the station's id (`station_id/2`), so a station
  of many steps pays its 10 once. The Main Event pays its own amount when `main_event_objective`
  succeeds. Nothing else pays: a step in the middle of a station, a station's optional objectives and
  a failed station (`:result` `:failure`) pay nothing, and neither does a station already paid today.

  `opts`: `:result` (`:failure` pays nothing), `:paid` (the character's paid stations today, default
  read from `:store`), `:store` (the module keeping them, default `BezgelorDb.RunRewards`).
  """
  @spec reward(map(), non_neg_integer(), non_neg_integer(), DateTime.t(), keyword()) ::
          {:ok, [tuple()]} | :none
  def reward(definition, character_id, step, now, opts \\ []) do
    run = Map.get(definition, :run)
    reward = (run || %{})[:reward]

    cond do
      run == nil or reward == nil ->
        :none

      Keyword.get(opts, :result) == :failure ->
        {:ok, []}

      reward["period"] != @period ->
        # (the store keeps the daily quest day; a period it does not know pays nothing)
        {:ok, []}

      step == main_objective(run) ->
        pay(step, reward["main_event"], reward["currency"], character_id, now, opts)

      not completes?(definition, step) ->
        {:ok, []}

      true ->
        [group] = [station_of(definition, step)]

        pay(
          station_id(definition, group),
          reward["station"],
          reward["currency"],
          character_id,
          now,
          opts
        )
    end
  end

  defp pay(_station, nil, _currency, _character_id, _now, _opts), do: {:ok, []}
  defp pay(_station, _amount, nil, _character_id, _now, _opts), do: {:ok, []}
  defp pay(nil, _amount, _currency, _character_id, _now, _opts), do: {:ok, []}

  defp pay(station, amount, currency, character_id, now, opts) do
    store = Keyword.get(opts, :store, BezgelorDb.RunRewards)
    paid = Keyword.get_lazy(opts, :paid, fn -> store.paid_today(character_id, now) end)

    if MapSet.member?(paid, station) do
      {:ok, []}
    else
      {:ok, _total} = store.mark_paid(character_id, [station], now)
      {:ok, [{:currency, currency, amount}]}
    end
  end

  @doc false
  def hash(seed, key) when is_integer(seed), do: :erlang.phash2(key, 0x3FFF_FFFF) * 2 + seed
end
