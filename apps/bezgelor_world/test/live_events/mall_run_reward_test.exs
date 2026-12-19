defmodule BezgelorWorld.LiveEvents.MallRunRewardTest do
  @moduledoc """
  What the SuperMall's run pays (owner decision 2026-12-19): 10 ColdCash for each station a run
  completes and 25 for the Main Event, each paid at most once a day per character and per station,
  the day turning over with the dailies (10:00 UTC, `QuestLog.next_reset/2`). A station that fails
  pays nothing, and so does a station's optional objective.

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
  @station 4574
  @other_station 4476
  @main_event 4577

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

    # The station is now paid for today.
    assert RunRewards.paid_today?(character.id, @station, now)
  end

  test "a second completion of the same station the same day pays nothing", %{
    character: character
  } do
    now = ~U[2026-12-19 12:00:00Z]
    assert {:ok, _actions} = reward(character, @station, now)

    assert {:ok, []} = reward(character, @station, now)

    # Another station of the same run still pays.
    assert {:ok, [{:currency, @cold_cash, 10}]} = reward(character, @other_station, now)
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
    refute RunRewards.paid_today?(character.id, @station, now)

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
  end

  test "what was paid today survives a relog: it is the character's own row", %{
    character: character
  } do
    now = ~U[2026-12-19 12:00:00Z]
    assert {:ok, _} = reward(character, @station, now)

    # A fresh read of the character's row (a relog) still knows the station is paid.
    assert RunRewards.paid_today?(character.id, @station, now)
    assert MapSet.member?(RunRewards.paid_today(character.id, now), @station)
    assert {:ok, total} = RunRewards.mark_paid(character.id, [@station], now)
    assert is_integer(total)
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
