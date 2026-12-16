defmodule BezgelorWorld.Scripts.HoldTheLine do
  @moduledoc """
  Hold the Line (4694, Galeras, GitHub #2055, report 2603): Darby's troopers fall back through Crosswind
  Fields while the Stormwing Falkrin chase them. "Speak with $(creature=50904) when you're ready to cover
  troopers in Crosswind Fields" (QuestObjective 16115) is Trooper Vog (50904, "Galeras - 4 - Q4694 - Trooper
  Vog - Holdout Flag Unit"), and the fight (16116, CompleteEvent of event 111) is the client's "Kill Stormwing
  Falkrin near $p(creature=17168) troopers in Crosswind Fields". Event 111 is "Criminal Enterprise: Overclock"
  in world 1323 (Crimelords of Whitevale), so no event of the client's runs here and the objective's marker
  (WorldLocation2 12649, where Vog stands) stood in for it: the step was done with the talk, with no fight.

  The fight is the quest's own Stormwing Strikers (Creature2 23953, "Galeras - 4 - Stormwing Striker - Q4694
  Holdout - Falkrin Male", levels 18-21; the defenders are Darby's Troopers 17169 and 17170, "Tract 4 Ep 2
  Holdout - Galeras"). Designed (docs/design/designed-values.md, Quests): a player within 30 m of the marker
  whose step 16115 is done and step 16116 is not is attacked by three waves of three Strikers (the data names
  the attacker but no count), each wave spawned 15 m out so it runs in, 10 s after the wave before falls. When
  the third falls the step is done for every such player within 30 m. With no such player near, the living wave
  is sent away and the fight starts again when one comes back.

  The assistant is spent once spoken with: Vog advanced 16115 and can advance nothing else of the quest, so
  the used-unit rule takes him out of that player's view (`Zone.Instance` `unit_done?`). That is the rule, not
  the objective's flag 0x20, which marks 16115 optional (`Quest.Info.optional?/2`). We leave the assistant as it
  is: the waves are his fight and come whether he is drawn or not, and no evidence says retail kept him.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Script.Context

  @quest 4694
  @objective 16_116
  # The fight's creature: "Galeras - 4 - Stormwing Striker - Q4694 Holdout - Falkrin Male".
  @attacker 23_953
  # WorldLocation2 12649, the marker of both steps, where Trooper Vog (50904) stands.
  @site {6207.619629, -888.804382, -2818.613525}
  @radius 30.0
  @check_ms 2_000
  @pause_ms 10_000
  @waves [:first, :second, :third]
  # 15 m out from the marker, so the wave runs in at the players standing there.
  @offsets [{-15.0, 0.0}, {9.0, 12.0}, {9.0, -12.0}]

  @doc "Does this script do QuestObjective `objective_id` (so the marker no longer stands in for it)?"
  def handles?(objective_id), do: objective_id == @objective

  @doc "The creatures of the waves."
  def attackers, do: [@attacker]

  @doc "Where the waves come: the marker's WorldLocation2 12649 in Galeras."
  def sites, do: [%{world: 51, area_id: 973, position: @site}]

  @doc "The marker the waves come at."
  def site, do: @site

  @impl true
  def on_load(_ctx), do: {[{:timer, :check, @check_ms}], nil}

  @impl true
  def on_timer(:check, _data, ctx) do
    tick = {:timer, :check, @check_ms}

    case {state(ctx), ready_players(ctx)} do
      {nil, [_ | _]} ->
        {[tick | spawn_wave(:first)], :first}

      {{:pause, wave}, []} ->
        {[tick, {:cancel_timer, {:wave, wave}}], nil}

      {{:pause, _wave}, _players} ->
        [tick]

      {wave, []} when wave in @waves ->
        {[tick, {:despawn, {:alive, {:spawned, wave}}}], nil}

      _ ->
        [tick]
    end
  end

  def on_timer({:wave, wave}, _data, ctx) do
    case ready_players(ctx) do
      [_ | _] -> {spawn_wave(wave), wave}
      [] -> {[], nil}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :creature, guid: guid}, _killer, ctx) do
    with wave when wave in @waves <- state(ctx),
         units = Context.spawned(ctx, wave),
         true <- guid in units,
         false <-
           Enum.any?(
             List.delete(units, guid),
             &match?(%{alive?: true}, Context.creature(ctx, &1))
           ) do
      case {wave, ready_players(ctx)} do
        {_, []} ->
          {[], nil}

        {:third, players} ->
          {Enum.map(players, &{:advance_objective, &1, @objective, 1}), nil}

        {wave, _players} ->
          next = next_wave(wave)
          {[{:timer, {:wave, next}, @pause_ms}], {:pause, next}}
      end
    else
      _ -> :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # The players at the marker whose talk step (16115) is done and whose fight (16116) is not.
  defp ready_players(ctx) do
    for %{guid: guid} <- Context.players_in_range(ctx, @site, @radius),
        Context.quest_state(ctx, guid, @quest) == 1,
        objectives = Context.quest_objectives(ctx, guid, @quest),
        at(objectives, 0) > 0 and at(objectives, 1) == 0,
        do: guid
  end

  defp at(objectives, index) when is_list(objectives), do: Enum.at(objectives, index) || 0
  defp at(_objectives, _index), do: 0

  defp next_wave(:first), do: :second
  defp next_wave(:second), do: :third

  defp spawn_wave(wave) do
    {x, y, z} = @site

    for {dx, dz} <- @offsets,
        do: {:spawn, @attacker, {x + dx, y, z + dz}, %{tag: wave, aggro: true}}
  end
end
