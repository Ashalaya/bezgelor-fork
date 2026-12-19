defmodule BezgelorWorld.LiveEvents.MallRunRewardTest do
  @moduledoc """
  What the SuperMall's run pays (owner decision 2026-12-19): 10 ColdCash for each station a run
  completes and 25 for the Main Event, each paid at most once a day per character and per station,
  the day turning over with the dailies (10:00 UTC, `QuestLog.next_reset/2`). A station that fails
  pays nothing, and so does a station's optional objective.

  A **station** is a group of steps, not a step: the 679 entry's station groups are `[4574, 4476]`
  (Deals), `[4537, 4502, 4503, 4504, 4505]` (Doorbuster), `[4616, 4480]` (Slashing Prices),
  `[4575, 4484]` (Fire Sale) and `[4562, 4581]` (Batteries). A station pays when its last step
  succeeds, so playing the five Doorbuster steps pays its 10 once, not 50, and the step that ends a
  station a run already paid for pays nothing.

  The rule is data in the 679 definition's `run.reward` (`BezgelorWorld.PublicEvent.Run.reward/5`);
  the amounts are paid through the ordinary character-currency path (ColdCash is CurrencyType 9,
  capped at the client's 5,000), so the player sees the usual currency-gain feedback. What was paid
  today is kept for the character (`BezgelorDb.RunRewards`), so a relog does not pay twice.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Inventory, RunRewards}
  alias BezgelorProtocol.Packets.World.ServerCombatReward
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @event 679
  @cold_cash 9
  # The two steps of the Deals station (the gather, then the PrICE Bar), and the other station groups.
  @deals [4574, 4476]
  @doorbuster [4537, 4502, 4503, 4504, 4505]
  @fire_sale [4575, 4484]
  @main_event 4577

  # The step whose success completes the station: its last one. What is kept as paid is the
  # station's id (`Run.station_id/2`), its first step, which is what a second completion checks.
  @station List.last(@deals)
  @station_first List.first(@deals)

  setup do
    Definitions.reload()
    {_account, character} = account_with_character()
    {:ok, character: character}
  end

  defp definition, do: Definitions.get(@event)

  defp cold_cash(character_id), do: Map.get(Inventory.money(character_id), @cold_cash, 0)

  # The actions a step's completion pays a character at `now`, as `PlayerQuests.reward/2` takes them.
  defp reward(character, step, now, paid \\ nil, opts \\ []) do
    paid = paid || RunRewards.paid_today(character.id, now)

    Run.reward(
      definition(),
      character.id,
      step,
      now,
      Keyword.merge([paid: paid, store: RunRewards], opts)
    )
  end

  test "a first completion of a station pays 10 ColdCash, and the player is told", %{
    character: character
  } do
    now = ~U[2026-12-19 12:00:00Z]

    assert {:ok, actions} = reward(character, @station, now)
    assert actions == [{:currency, @cold_cash, 10}]

    # Paid through the ordinary currency path, with the client's money stat (8 is ColdCash's field).
    assert %ServerCombatReward{stat: 8, new_value: 10} =
             ServerCombatReward.currency(@cold_cash, 10)

    # Paid, and the character's ColdCash goes up by the same path.
    assert {:ok, 10} = BezgelorWorld.Quest.DbStore.add_currency(character.id, @cold_cash, 10)
    assert cold_cash(character.id) == 10

    # The station is now paid for today, under the station's id.
    assert RunRewards.paid_today?(character.id, Run.station_id(definition(), @deals), now)
  end

  test "a station pays 10 once, not 10 a step", %{character: character} do
    now = ~U[2026-12-19 12:00:00Z]

    # Deals is the two steps 4574 and 4476: the gather pays nothing, the step that ends the station
    # pays its 10, and the station pays nothing again after that.
    assert {:ok, []} = reward(character, @station_first, now)
    assert {:ok, [{:currency, @cold_cash, 10}]} = reward(character, @station, now)
    assert {:ok, []} = reward(character, @station, now)

    # The Doorbuster is five steps: the four before its last pay nothing, its last pays 10 once.
    actions = for step <- @doorbuster, do: elem(reward(character, step, now), 1)

    assert Enum.count(actions, &(&1 != [])) == 1
    assert List.first(Enum.reject(actions, &(&1 == []))) == [{:currency, @cold_cash, 10}]

    # The Fire Sale is another station, so it pays on its own.
    assert {:ok, []} = reward(character, hd(@fire_sale), now)
    assert {:ok, [{:currency, @cold_cash, 10}]} = reward(character, List.last(@fire_sale), now)
  end

  test "a second completion of the same station the same day pays nothing", %{
    character: character
  } do
    now = ~U[2026-12-19 12:00:00Z]
    assert {:ok, _actions} = reward(character, @station, now)

    assert {:ok, []} = reward(character, @station, now)

    # Another station of the same run still pays.
    assert {:ok, [{:currency, @cold_cash, 10}]} = reward(character, List.last(@fire_sale), now)
  end

  test "the next day pays the station again", %{character: character} do
    day_one = ~U[2026-12-19 12:00:00Z]
    # 09:59 UTC the next morning is still the same quest day; 10:00 starts the next.
    same_day = ~U[2026-12-20 09:59:00Z]
    next_day = ~U[2026-12-20 10:00:00Z]

    assert {:ok, _} = reward(character, @station, day_one)

    assert {:ok, []} = reward(character, @station, same_day)
    assert {:ok, [{:currency, @cold_cash, 10}]} = reward(character, @station, next_day)
  end

  test "a station that failed pays nothing, and a station's optional objective pays nothing", %{
    character: character
  } do
    now = ~U[2026-12-19 12:00:00Z]

    assert {:ok, []} = reward(character, @station, now, nil, result: :failure)
    refute RunRewards.paid_today?(character.id, Run.station_id(definition(), @deals), now)

    # The station was not paid by its failed step, so its next success still pays.
    assert {:ok, [{:currency, @cold_cash, 10}]} = reward(character, @station, now)

    # 4543 is the timed bonus beside the Deals step: an optional objective, not a station.
    assert {:ok, []} = reward(character, 4543, now)
    # So is a stage of the Main Event, which pays with the Main Event itself.
    assert {:ok, []} = reward(character, 5060, now)
  end

  test "the Main Event pays 25, once a day", %{character: character} do
    now = ~U[2026-12-19 12:00:00Z]

    assert {:ok, [{:currency, @cold_cash, 25}]} = reward(character, @main_event, now)
    assert {:ok, []} = reward(character, @main_event, now)

    later = ~U[2026-12-20 10:01:00Z]
    assert {:ok, [{:currency, @cold_cash, 25}]} = reward(character, @main_event, later)

    # The Main Event is its own station: paying a station leaves it unpaid.
    other = ~U[2026-12-19 13:00:00Z]
    assert {:ok, [{:currency, @cold_cash, 10}]} = reward(character, @station, other)
    assert {:ok, [{:currency, @cold_cash, 25}]} = reward(character, @main_event, other)
  end

  test "what was paid today survives a relog: it is the character's own row", %{
    character: character
  } do
    now = ~U[2026-12-19 12:00:00Z]
    assert {:ok, _} = reward(character, @station, now)

    # A fresh read of the character's row (a relog) still knows the station is paid.
    station = Run.station_id(definition(), @deals)
    assert RunRewards.paid_today?(character.id, station, now)
    assert MapSet.member?(RunRewards.paid_today(character.id, now), station)
    assert {:ok, total} = RunRewards.mark_paid(character.id, [station], now)
    assert is_integer(total)
  end

  test "the station groups are the data's: each station is a group of steps" do
    stations = definition().run.stations

    # Every station of the pool is a list of steps, and 4574 and 4476 belong to one.
    assert length(stations) >= 5

    assert Enum.any?(stations, fn group ->
             flat = List.flatten(group)
             @station in flat and @station_first in flat
           end),
           "the Deals steps are not one station: #{inspect(stations)}"

    # The station groups partition the steps: no step is in two of them.
    steps = Enum.flat_map(stations, &List.flatten/1)
    assert steps == Enum.uniq(steps)

    # No station of the pool names the Main Event.
    for group <- stations, do: refute(@main_event in List.flatten(group))
  end

  test "the amounts and the period are the data's, not the code's" do
    reward = definition().run.reward
    assert reward["currency"] == @cold_cash
    assert reward["station"] == 10
    assert reward["main_event"] == 25
    assert reward["period"] == "daily"

    # ColdCash is the client's Winterfest currency, capped at 5,000.
    assert BezgelorDb.Schema.CharacterCurrency.currency_info(:cold_cash).max == 5_000
    assert Inventory.currency_field(@cold_cash) == :cold_cash
  end
end
