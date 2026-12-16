defmodule BezgelorWorld.Scripts.BuzzbingOnslaught do
  @moduledoc """
  Buzzbing Onslaught (5980, Auroria, GitHub #2160): after "Gather honey from a barrel" (9085, the Barrel of Honey
  26749, "Q5980 - Barrel of Honey - Holdout Flag"), "Defend the honey supplies from Buzzbings at the Protostar
  Honeyworks" (QuestObjective 9054) is the CompleteEvent of public event 209. That row is "Complete the Arena", an
  event of world 1535, so the marker (WorldLocation2 20123, at the barrel) stood in for it and the quest was
  achieved as soon as the barrel was used, with no fight.

  Designed (docs/design/designed-values.md, Quests): a player who holds the defence step, the barrel's step done,
  within 25 m of the marker, is attacked by two waves of the quest's own Honeyhive Ransackers (Creature2 26757
  "Q5980_Honeyhive Ransacker - Standard - Horde" twice and 26746 "... - THIEF", levels 17-18, Faction2 257,
  hostile to players), from 12 m around the barrel. When the first wave falls the second comes; when the second
  falls, the step is done for every holder within 50 m. A holder leaving that range sends the waves away, so the
  defence can be tried again. The two waves of three are ours: the client holds no wave rows for the quest.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Script.Context

  @quest 5980
  @objective 9054
  # WorldLocation2 20123, the marker of the quest's three steps, at the barrel.
  @site {-1372.181, -893.542, -2309.808}
  @radius 25.0
  @leave_radius 50.0
  @check_ms 2_000
  @wave [26_757, 26_757, 26_746]
  @offsets [{-12.0, 4.0}, {12.0, 4.0}, {0.0, -12.0}]

  @doc "Does this script do QuestObjective `objective_id` (so the marker no longer stands in for it)?"
  def handles?(objective_id), do: objective_id == @objective

  @doc "The creatures of the waves."
  def attackers, do: Enum.uniq(@wave)

  @doc false
  def site, do: %{world: 22, position: @site, radius: @radius}

  @impl true
  def on_load(_ctx), do: [{:timer, :check, @check_ms}]

  @impl true
  def on_timer(:check, _data, ctx) do
    tick = {:timer, :check, @check_ms}

    case {state(ctx), holders(ctx, @radius), holders(ctx, @leave_radius)} do
      {nil, [_ | _], _} -> {[tick | wave(:first)], :first}
      {wave, _, []} when wave != nil -> {[tick, {:despawn, {:alive, {:spawned, wave}}}], nil}
      _ -> [tick]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :creature, guid: guid}, _killer, ctx) do
    with wave when wave in [:first, :second] <- state(ctx),
         units = Context.spawned(ctx, wave),
         true <- guid in units,
         false <- Enum.any?(List.delete(units, guid), &match?(%{alive?: true}, Context.creature(ctx, &1))) do
      case {wave, holders(ctx, @leave_radius)} do
        {_, []} -> {[], nil}
        {:first, _} -> {wave(:second), :second}
        {:second, players} -> {Enum.map(players, &{:advance_objective, &1, @objective, 1}), nil}
      end
    else
      _ -> :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # Holders of the defence step whose barrel step is done (objectives: find, barrel, defend).
  defp holders(ctx, radius) do
    for %{guid: guid} <- Context.players_in_range(ctx, @site, radius),
        Context.quest_state(ctx, guid, @quest) == 1,
        match?([_, 1, 0], Context.quest_objectives(ctx, guid, @quest)),
        do: guid
  end

  defp wave(tag) do
    {x, y, z} = @site

    for {creature, {dx, dz}} <- Enum.zip(@wave, @offsets),
        do: {:spawn, creature, {x + dx, y, z + dz}, %{tag: tag, aggro: true}}
  end
end
