defmodule BezgelorWorld.Scripts.ExoLab14Defence do
  @moduledoc """
  Last One In, Shut the Door (4853), Exo-Lab 14 in Algoroc: "Fend off Exo-Lab security measures while Belle repairs
  the fractured Caretaker node" (QuestObjective 6751, after Exo-Lab Door Control Console 1, Creature2 18341; and 6852,
  after Console 2, 18342). The objectives name PublicEvents 97 (not in PublicEvent.tbl) and 98 (another map's), so no
  event of the client's runs here; the script is the defence.

  In retail, using a console starts two waves at it (a client test and a retail recording, which shows a "Next wave
  in" bar): first an Augmented XAS Scientist and two Eldan Probes, then an Eldan Augmentor. The creatures are the
  quest's "Q4853 - Holdout" rows (Augmented XAS Scientist 23993 and 22291, Eldan Probebot 22290, Eldan Augmentor Bot
  22293). When the second wave is dead the step is done for every player on it in the room. Jabbithole's users saw
  the three kinds fight about 10 m west of each console (medians (4936, -1224, -4258) and (4929, -1223, -4188)): the
  waves come in there. The pause before the second wave (10 s), the 30 m room and which scientist comes at which
  console are designed.

  A player on the step who is in the room (after a wipe, a relog, or the console used before) starts the waves again.
  With no such player in the room the waves are removed.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Script.Context

  @quest 4853
  @check_ms 3_000
  @pause_ms 10_000
  @room 30.0

  # Console => its objectives (the console's step, the defence) by index in the quest, the fight's place, the waves.
  @consoles %{
    18_341 => %{
      key: :c1,
      console_step: 1,
      defence_step: 2,
      objective: 6751,
      site: {4936.0, -1224.4, -4258.0},
      waves: %{first: [23_993, 22_290, 22_290], second: [22_293]}
    },
    18_342 => %{
      key: :c2,
      console_step: 3,
      defence_step: 4,
      objective: 6852,
      site: {4929.0, -1224.4, -4188.0},
      waves: %{first: [22_291, 22_290, 22_290], second: [22_293]}
    }
  }
  @offsets [{-6.0, 0.0}, {-5.0, 4.0}, {-5.0, -4.0}]

  def handles?(objective_id),
    do: Enum.any?(Map.values(@consoles), &(&1.objective == objective_id))

  def attackers,
    do:
      @consoles
      |> Map.values()
      |> Enum.flat_map(&(&1.waves.first ++ &1.waves.second))
      |> Enum.uniq()

  def sites, do: for({_, c} <- @consoles, do: %{world: 51, area_id: 786, position: c.site})
  def consoles, do: @consoles

  @impl true
  def on_load(_ctx), do: {[{:timer, :check, @check_ms}], %{}}

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: id}, kind, ctx)
      when kind in [:activate, :plain] and is_map_key(@consoles, id) do
    c = Map.fetch!(@consoles, id)
    state = Context.state(ctx) || %{}

    # The console's own use is the step before the defence; it may not be counted yet when this runs.
    objectives = Context.quest_objectives(ctx, guid, @quest)

    # The step before the console's is done (a console out of turn starts nothing), the defence is not.
    if is_nil(state[c.key]) and Context.quest_state(ctx, guid, @quest) == 1 and
         at(objectives, c.console_step - 1) > 0 and at(objectives, c.defence_step) == 0,
       do: {spawn_wave(c, :first), Map.put(state, c.key, :first)},
       else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:check, _data, ctx) do
    state = Context.state(ctx) || %{}

    {actions, state} =
      Enum.reduce(Map.values(@consoles), {[{:timer, :check, @check_ms}], state}, fn c,
                                                                                    {acts, st} ->
        case {st[c.key], ready_players(ctx, c)} do
          {nil, [_ | _]} ->
            {acts ++ spawn_wave(c, :first), Map.put(st, c.key, :first)}

          {nil, []} ->
            {acts, st}

          {:pause, []} ->
            {acts, Map.delete(st, c.key)}

          {:pause, _} ->
            {acts, st}

          {wave, []} ->
            {acts ++ [{:despawn, {:alive, {:spawned, tag(c, wave)}}}], Map.delete(st, c.key)}

          _ ->
            {acts, st}
        end
      end)

    {actions, state}
  end

  def on_timer({:second, id}, _data, ctx) do
    c = Map.fetch!(@consoles, id)
    state = Context.state(ctx) || %{}

    if state[c.key] == :pause and ready_players(ctx, c) != [],
      do: {spawn_wave(c, :second), Map.put(state, c.key, :second)},
      else: :ok
  end

  @impl true
  def on_unit_death(%{type: :creature, guid: guid}, _killer, ctx) do
    state = Context.state(ctx) || %{}

    Enum.find_value(@consoles, :ok, fn {id, c} ->
      with wave when wave in [:first, :second] <- state[c.key],
           units = Context.spawned(ctx, tag(c, wave)),
           true <- guid in units,
           false <-
             Enum.any?(
               List.delete(units, guid),
               &match?(%{alive?: true}, Context.creature(ctx, &1))
             ) do
        case wave do
          :first ->
            {[{:timer, {:second, id}, @pause_ms}], Map.put(state, c.key, :pause)}

          :second ->
            credit = for p <- ready_players(ctx, c), do: {:advance_objective, p, c.objective, 1}
            {credit, Map.delete(state, c.key)}
        end
      else
        _ -> nil
      end
    end)
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # The players in the room whose console step is done and whose defence is not.
  defp ready_players(ctx, c) do
    for %{guid: guid} <- Context.players_in_range(ctx, c.site, @room),
        Context.quest_state(ctx, guid, @quest) == 1,
        objectives = Context.quest_objectives(ctx, guid, @quest),
        at(objectives, c.console_step) > 0 and at(objectives, c.defence_step) == 0,
        do: guid
  end

  defp at(objectives, index) when is_list(objectives), do: Enum.at(objectives, index) || 0
  defp at(_objectives, _index), do: 0

  defp tag(c, wave), do: {c.key, wave}

  defp spawn_wave(c, wave) do
    {x, y, z} = c.site

    for {creature, {dx, dz}} <- Enum.zip(Map.fetch!(c.waves, wave), @offsets),
        do: {:spawn, creature, {x + dx, y, z + dz}, %{tag: tag(c, wave), aggro: true}}
  end
end
