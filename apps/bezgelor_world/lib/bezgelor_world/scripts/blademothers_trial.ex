defmodule BezgelorWorld.Scripts.BlademothersTrial do
  @moduledoc """
  Blademother's Refuge (6371, Wilderrun, world 22): after Deathbringer Sybil's call (QuestObjective 14703), "Defeat
  all of Tresayne's best Torine warriors to pass the final trial" (14704) is the CompleteEvent of public event 452,
  which PublicEvent.tbl does not have (451 and 453 are there). Its marker, WorldLocation2 32819, is the crystal in
  the centre of the arena, so the marker stood in for the event (`ObjectiveRules.event_stand_in?/1`) and the step was
  done as soon as the player walked up to the crystal, with no fight (report 2854).

  The trials are the fight: a player on the step whose talk is done and who is within 30 m of the crystal is met by
  three waves of the quest's own "Q6371 - Sanct of Maiden Holdout" units (Creature2 descriptions), a few metres from
  the crystal and attacking: Torine Initiates (40980, level 35, three of them), then Ardunna the Huntress (40963),
  Slice (40970) and Dice (40971), then the Heart (40972), Teeth (40973) and Daughter of Vitara (40978). A wave comes
  when the one before it is dead, 10 s later, and when the third falls the step is done for every player on it
  within 30 m. With no such player left in the arena the living wave goes away, so a wipe or leaving restarts the
  trial from the first wave. The number of Torine Initiates in the first wave, the offsets, the pause, the arena and
  the restart are designed (docs/design/designed-values.md, Quests).
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Script.Context

  @quest 6371
  @objective 14_704
  # The quest's steps: 14703 "Speak with Deathbringer Sybil" is first, the trial second.
  @talk_step 0
  @trial_step 1
  # WorldLocation2 32819, the crystal in the centre of the arena.
  @site {1254.028564, -753.62738, -3156.219727}
  @arena 30.0
  @check_ms 3_000
  @pause_ms 10_000

  # The waves, in order: the quest's "Q6371 - Sanct of Maiden Holdout" rows. Wave 1 names no count; three is ours.
  @waves [
    [40_980, 40_980, 40_980],
    [40_963, 40_970, 40_971],
    [40_972, 40_973, 40_978]
  ]
  @offsets [{4.0, 3.0}, {-4.0, 4.0}, {-1.0, -5.0}]

  @doc "Does this script do QuestObjective `objective_id` (so the marker no longer stands in for it)?"
  def handles?(objective_id), do: objective_id == @objective

  @doc "The creatures of the waves."
  def attackers, do: @waves |> List.flatten() |> Enum.uniq()

  @doc false
  def sites, do: [%{world: 22, area_id: 2555, position: @site}]

  @impl true
  def on_load(_ctx), do: {[{:timer, :check, @check_ms}], nil}

  @impl true
  def on_timer(:check, _data, ctx) do
    tick = {:timer, :check, @check_ms}

    case {state(ctx), ready_players(ctx)} do
      {nil, [_ | _]} -> {[tick | spawn_wave(0)], 0}
      {:pause, []} -> {[tick], nil}
      {:pause, _} -> {[tick], :pause}
      {wave, []} when is_integer(wave) -> {[tick, {:despawn, {:alive, {:spawned, wave}}}], nil}
      # Nobody on the step in the arena and no fight, or a fight under way: only the next check.
      _ -> [tick]
    end
  end

  def on_timer({:wave, index}, _data, ctx) do
    if state(ctx) == :pause and ready_players(ctx) != [],
      do: {spawn_wave(index), index},
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :creature, guid: guid}, _killer, ctx) do
    with index when is_integer(index) <- state(ctx),
         units = Context.spawned(ctx, index),
         true <- guid in units,
         false <-
           Enum.any?(
             List.delete(units, guid),
             &match?(%{alive?: true}, Context.creature(ctx, &1))
           ) do
      if index == length(@waves) - 1 do
        credit = for p <- ready_players(ctx), do: {:advance_objective, p, @objective, 1}
        {credit, nil}
      else
        {[{:timer, {:wave, index + 1}, @pause_ms}], :pause}
      end
    else
      _ -> :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # The players in the arena whose talk is done and whose trial is not.
  defp ready_players(ctx) do
    for %{guid: guid} <- Context.players_in_range(ctx, @site, @arena),
        Context.quest_state(ctx, guid, @quest) == 1,
        objectives = Context.quest_objectives(ctx, guid, @quest),
        at(objectives, @talk_step) > 0 and at(objectives, @trial_step) == 0,
        do: guid
  end

  defp at(objectives, index) when is_list(objectives), do: Enum.at(objectives, index) || 0
  defp at(_objectives, _index), do: 0

  defp spawn_wave(index) do
    {x, y, z} = @site

    for {creature, {dx, dz}} <- Enum.zip(Enum.at(@waves, index), @offsets),
        do: {:spawn, creature, {x + dx, y, z + dz}, %{tag: index, aggro: true}}
  end
end
