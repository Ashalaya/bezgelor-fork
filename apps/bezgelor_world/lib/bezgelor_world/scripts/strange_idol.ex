defmodule BezgelorWorld.Scripts.StrangeIdol do
  @moduledoc """
  Strange Idol (5323, Galeras, GitHub #2148): "Survive an ambush by the Stormwing Falkrin at the Windy Hollow"
  (QuestObjective 8098, CompleteEvent of public event 139, marker WorldLocation2 26346 on the Falkrin Idol 22320).
  PublicEvent.tbl has no row 139, so the marker stood in for the event (`ObjectiveRules.event_stand_in?/1`) and the
  quest was achieved on arrival, with no fight.

  Designed (docs/design/designed-values.md, Quests): a player who holds the step and comes within 20 m of the
  idol is ambushed by three Stormwing Falkrin of Galeras' Tract 4 at the quest's level (Stormwing Butcher 14609
  twice, levels 19-21, and Stormwing Warrior 14613, 20-22: none is tagged for the quest, and no Stormwing unit is
  captured near the idol, so the wave is ours). They come from 10 m around the idol and attack; when the last
  falls, the step is done for every holder still near. A holder who leaves sends the ambush away, so it can be
  tried again. The captured Holdout Flag Unit (35363, "Q5323", 15 m from the idol) says a fight took place here.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Script.Context

  @quest 5323
  @objective 8098
  # The Falkrin Idol 22320 as captured, on WorldLocation2 26346.
  @site {5817.6, -902.8, -2947.7}
  @radius 20.0
  @leave_radius 40.0
  @check_ms 2_000
  @ambush [14_609, 14_613, 14_609]
  @offsets [{-8.0, 6.0}, {8.0, 6.0}, {0.0, -10.0}]

  @doc "Does this script do QuestObjective `objective_id` (so the marker no longer stands in for it)?"
  def handles?(objective_id), do: objective_id == @objective

  @doc "The creatures of the ambush."
  def attackers, do: Enum.uniq(@ambush)

  @doc false
  def site, do: %{world: 51, position: @site, radius: @radius}

  @impl true
  def on_load(_ctx), do: [{:timer, :check, @check_ms}]

  @impl true
  def on_timer(:check, _data, ctx) do
    tick = {:timer, :check, @check_ms}

    case {state(ctx), holders(ctx, @radius), holders(ctx, @leave_radius)} do
      {nil, [_ | _], _} -> {[tick | ambush()], :ambush}
      {:ambush, _, []} -> {[tick, {:despawn, {:alive, {:spawned, :ambush}}}], nil}
      _ -> [tick]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :creature, guid: guid}, _killer, ctx) do
    with :ambush <- state(ctx),
         units = Context.spawned(ctx, :ambush),
         true <- guid in units,
         false <- Enum.any?(List.delete(units, guid), &match?(%{alive?: true}, Context.creature(ctx, &1))) do
      {Enum.map(holders(ctx, @leave_radius), &{:advance_objective, &1, @objective, 1}), nil}
    else
      _ -> :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  defp holders(ctx, radius) do
    for %{guid: guid} <- Context.players_in_range(ctx, @site, radius),
        Context.quest_state(ctx, guid, @quest) == 1,
        Context.quest_objectives(ctx, guid, @quest) == [0],
        do: guid
  end

  defp ambush do
    {x, y, z} = @site

    for {creature, {dx, dz}} <- Enum.zip(@ambush, @offsets),
        do: {:spawn, creature, {x + dx, y, z + dz}, %{tag: :ambush, aggro: true}}
  end
end
