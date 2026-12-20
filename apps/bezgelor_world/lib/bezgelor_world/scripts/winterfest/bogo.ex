defmodule BezgelorWorld.Scripts.Winterfest.Bogo do
  @moduledoc """
  BOGO, the "Buy One, Get One" Boards store of the SuperMall's public event 679 (Winterfest,
  world 3094): a board of face-down gifts, and ten matching pairs win the station (objective 4475,
  count 10).

  The client's rows give the store: the BOGO Board (Creature2 68959, its proxy Spell4 80372), the
  three kinds of gift (Knickknack 68113 green, Bric-a-brac 68133 blue, Gimcrack 68184 red), the
  match spells of each kind (80217, 78049, 80218) and the mismatch spell (78050).

  What the client does not give, and what is designed here (`docs/design/designed-values.md`,
  "The Winterfest mall stations"):

    * using a gift turns it over; the second gift used is compared with the first;
    * two of a kind are a pair: the client's own match spell of that kind plays and 4475 counts one
      (the definition credits 4475 for the store's script, not for a unit: `credit` names no
      creature, so the script advances it). A pair's two gifts are matched for good: using them
      again does nothing, so one pair counts once;
    * two of different kinds turn back: the mismatch spell plays and nothing counts;
    * using the same gift twice in a row does nothing (the first is still face down);
    * a dead member turns nothing over, and a gift does nothing unless 4475 is open. The script hears the objective open and close, so a
      pair made earlier in the run cannot open the goal out of turn (`{:public_event, :advance}` on an
      inactive objective would activate it).

  A pair counts through `{:public_event, :advance, ...}`, so the station ends with `succeed_with`
  (4542, the two-minute goal) as the definition says. The board's ten pairs are placed by the
  station's own data (`BezgelorWorld.WinterfestStations`), not by the run's instance document.
  """

  use BezgelorWorld.Script, map: 3094

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.WinterfestStations

  @event WinterfestStations.event()
  @bogo 4475
  @timer 4542

  @initial %{turned: nil, matched: MapSet.new(), open?: false}

  @impl true
  def on_load(_ctx), do: {[], @initial}

  # A gift is used with `ClientActivateUnit` (`:plain`): the client gives the three gift units no
  # activate spell of their own, so there is no `:activate` credit to hear. The board (Creature2
  # 68959) has no interaction rule: the client gives it a proxy spell (80372) but no rule to play.
  @impl true
  def on_activate(player, %{creature_id: creature_id} = unit, :plain, ctx) do
    data = WinterfestStations.station(:bogo)

    case kind_of(data, creature_id) do
      nil -> :ok
      gift -> turn_gift(player, unit, gift, ctx, data)
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp kind_of(nil, _creature_id), do: nil

  defp kind_of(data, creature_id) do
    Enum.find_value(data[:gifts] || %{}, fn {kind, id} -> if id == creature_id, do: kind end)
  end

  defp turn_gift(player, unit, kind, ctx, data) do
    state = current(ctx)

    cond do
      not Map.get(player, :alive?, true) ->
        :ok

      not state.open? ->
        :ok

      MapSet.member?(state.matched, unit.guid) ->
        :ok

      state.turned == nil ->
        {[], %{state | turned: {unit.guid, kind}}}

      match?({guid, _kind} when guid == unit.guid, state.turned) ->
        :ok

      match?({_guid, ^kind}, state.turned) ->
        {guid, _} = state.turned

        {[
           {:visual, player.guid, data[:match_spells][kind]},
           {:public_event, :advance, @event, @bogo, 1}
         ],
         %{state | turned: nil, matched: MapSet.put(MapSet.put(state.matched, guid), unit.guid)}}

      true ->
        {[{:visual, player.guid, data[:mismatch_spell]}], %{state | turned: nil}}
    end
  end

  # 4475 opens: the store's board is ready. The goal succeeds or fails: the next station of the run
  # starts with a fresh board, so the store keeps no gift turned over and no matched pair.
  @impl true
  def on_public_event_objective(@event, @bogo, :active, _count, ctx),
    do: {[], %{current(ctx) | open?: true}}

  def on_public_event_objective(@event, @bogo, status, _count, _ctx)
      when status in [:succeeded, :failed],
      do: {[], @initial}

  # The two-minute goal ran out while the board is open: the step ends, so the run moves on, and the
  # station is not won (the run's time goal failed).
  def on_public_event_objective(@event, @timer, :failed, _count, ctx) do
    state = current(ctx)

    if state.open?,
      do: {[{:public_event, :succeed, @event, @bogo}], state},
      else: :ok
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, _result, _ctx), do: {[], @initial}
  def on_public_event_finish(_event, _result, _ctx), do: :ok

  defp current(ctx), do: Context.state(ctx) || @initial
end
