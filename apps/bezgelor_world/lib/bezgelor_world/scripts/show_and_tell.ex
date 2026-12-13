defmodule BezgelorWorld.Scripts.ShowAndTell do
  @moduledoc """
  "Show and Tell" (Quest2 4766, Galeras; issue #925, GitHub #1585): the steps retail's server script ran,
  in the order and at the times a recording of the quest on the retail servers shows ([Wildstar Show And
  Tell, 2016](https://www.youtube.com/watch?v=4kMmRQpkbQc); docs/design/designed-values.md, Quests).

  The quest's objectives, by index: 0 talk to Mesmer Radu (6637, his personal unit 22274), 1 "Use Radu's
  illusions to learn the Captured Crimson Airman's greatest fear" (6583), 2 "Use the Buzzbing Capture Device
  on a Honeysting buzzbing" (6606: the quest's item 12464 casts 26751 at a buzzbing and counts as using
  it), 3 "Return the Captive Honeysting Buzzbing to Radu" (7525), 4 "Listen to Radu" (7551). Steps 1, 3 and
  4 are this script's (`objectives:`): the general rules (a use of the airman, a walk to Radu or into the
  marker of step 4) do not do them.

    * **Radu** (step 0 done): the illusions' bar (Spell4 26722 "Project Fears", ActionBarSet 138: the four
      threats 26718-26721) and his two lines, "Thank you for coming..." (text 158487) and 5 s later "Fear is
      a powerful weapon..." (158145).
    * **A threat** near the airman (`Threats`): five phantoms of the threat's creature (Phantom Jabbit
      17645, Girrok 17646, Buzzbing 17648, Gronyx 17647) run about the airman for 6 s; 3 s after the cast
      the airman answers (158161, 158162, 158176, 158177: he laughs at three, cowers at the buzzbing),
      and 7 s after it Radu judges (158186 "inaccurate", or for the buzzbing 158185 "You have divined his
      greatest fear!", which does step 1). The buzzbing takes the bar away at once.
    * **The capture** (`Capture`, 26751): the caught buzzbing goes from the player's view, and the Captive
      Honeysting Buzzbing 18400 takes its place, follows the player (`follow_ms/0`, 3 m behind as a pet
      walks) on the leash beam 26753 ("Controlling Buzzbing (Leash) - Beam Visual Fluff").
    * **The return**: within `return_reach/0` of the airman, step 3 is done; then the airman confesses
      (158431, 3 s), Radu answers (158432, 8 s, and the captive goes), and sends the player to Commander
      Kriton (177403, 12 s); step 4 is done 14.5 s after the return.

  A player who comes back into the zone holding step 3 gets a captive at their side again; one holding step
  4 gets it done (the lines were missed). Abandoning the quest takes the bar, the captive and the phantoms
  away and gives the buzzbing back.
  """
  use BezgelorWorld.Script, map: 51, objectives: [6583, 7525, 7551]

  alias BezgelorWorld.Script.Context

  @quest 4766
  @talk_index 0
  @fear_index 1
  @capture_index 2
  @return_index 3
  @listen_index 4
  @fear 6583
  @return 7525
  @listen 7551

  @radu 22_274
  @airman 17_621
  @captive 18_400
  @project_fears 26_722
  @leash 26_753
  @buzzbing_threat 26_720

  @phantom_of %{26_718 => 17_645, 26_719 => 17_646, 26_720 => 17_648, 26_721 => 17_647}
  @reaction_of %{26_718 => 158_161, 26_719 => 158_162, 26_720 => 158_176, 26_721 => 158_177}

  @greet 158_487
  @ask 158_145
  @wrong 158_186
  @right 158_185
  @confess 158_431
  @fine_work 158_432
  @take_info 177_403

  # Emotes: 29 laugh, 239 cower.
  @laugh 29
  @cower 239

  # From the recording (the chat log's lines at a quarter second): Radu's second line 5 s after his first; a
  # threat answered 3 s after the cast and judged 7 s after it; the phantoms about the airman for 6 s; after
  # the return the airman at 3 s, Radu at 8 s (the captive gone) and 12 s, the last step at 14.5 s.
  @ask_ms 5_000
  @reaction_ms 3_000
  # The airman cowers 5.5 s after the buzzbing (recording 0:35.0 to 0:40.5).
  @cower_ms 5_500
  @verdict_ms 7_000
  @phantoms_ms 6_000
  @confess_ms 3_000
  @fine_work_ms 8_000
  @take_info_ms 12_000
  @listen_ms 14_500

  # Designed: how near the airman a threat counts and the bar is given; how near him the return counts (in
  # the recording it counted 6 to 8 m in front of him); the phantoms' ring about him.
  @airman_reach 20.0
  @return_reach 8.0
  @phantoms 5
  @phantom_ring 3.5
  @phantom_speed 4.0

  # The captive follows as a vanity pet does (`BezgelorWorld.Zone.VanityPets`): every half second, when it
  # is 5 m or more from the player, to 3 m from them.
  @follow_ms 500
  @follow_distance 3.0
  @recalculate_distance 5.0
  @captive_speed 9.0

  @doc false
  def quest, do: @quest
  def project_fears, do: @project_fears
  def airman, do: @airman
  def captive, do: @captive
  def airman_reach, do: @airman_reach
  def return_reach, do: @return_reach
  def follow_ms, do: @follow_ms
  def phantom_of, do: @phantom_of

  def timings,
    do: %{
      ask: @ask_ms,
      reaction: @reaction_ms,
      cower: @cower_ms,
      verdict: @verdict_ms,
      phantoms: @phantoms_ms,
      confess: @confess_ms,
      fine_work: @fine_work_ms,
      take_info: @take_info_ms,
      listen: @listen_ms
    }

  @doc "Is the player's open step of 4766 the one at index `index` (the steps before it done, it not)?"
  def open_step?(ctx, player, index) do
    with 1 <- Context.quest_state(ctx, player, @quest),
         progress when is_list(progress) <- Context.quest_objectives(ctx, player, @quest),
         true <- length(progress) > index do
      Enum.all?(Enum.take(progress, index), &(&1 >= 1)) and Enum.at(progress, index) == 0
    else
      _ -> false
    end
  end

  @impl true
  def on_load(_ctx), do: {[], %{caught: %{}, epilogue: MapSet.new()}}

  # -- Radu ----------------------------------------------------------------------------------------

  @impl true
  def on_objective_update(%{guid: player}, @quest, @talk_index, progress, _ctx)
      when progress >= 1,
      do: [
        {:apply_aura, player, @project_fears},
        {:say, {:creature_id, @radu}, {:text_id, @greet}},
        {:timer, {:ask, player}, @ask_ms}
      ]

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  # -- the threats, the capture --------------------------------------------------------------------

  @impl true
  def on_signal(:threat, %{player: player, spell: spell}, ctx) do
    with true <- open_step?(ctx, player, @fear_index),
         %{position: at} <- airman_near(ctx, player, @airman_reach) do
      # The buzzbing, his greatest fear: the bar goes at once, and he cowers.
      fear =
        if spell == @buzzbing_threat,
          do: [{:remove_aura, player, @project_fears}, {:timer, {:cower, player}, @cower_ms}],
          else: []

      phantoms(player, Map.fetch!(@phantom_of, spell), at) ++
        [
          {:timer, {:phantoms_gone, player}, @phantoms_ms},
          {:timer, {:reaction, player}, @reaction_ms, spell},
          {:timer, {:verdict, player}, @verdict_ms, spell}
        ] ++ fear
    else
      _ -> :ok
    end
  end

  def on_signal(:captured, %{player: player, targets: targets}, ctx) do
    caught =
      Enum.find(
        targets,
        &match?(%{creature_id: id} when id != @captive, Context.creature(ctx, &1))
      )

    with true <- open_step?(ctx, player, @capture_index) or open_step?(ctx, player, @return_index),
         [] <- Context.spawned(ctx, {:captive, player}),
         %{position: at} <- caught && Context.creature(ctx, caught) do
      state = script_state(ctx)

      {[{:hide_from, player, caught} | captive(player, at)],
       %{state | caught: Map.put(state.caught, player, caught)}}
    else
      _ -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # -- timers --------------------------------------------------------------------------------------

  @impl true
  def on_timer({:ask, _player}, _data, _ctx),
    do: [{:say, {:creature_id, @radu}, {:text_id, @ask}}]

  def on_timer({:phantoms_gone, player}, _data, ctx),
    do:
      for(
        i <- 1..@phantoms,
        Context.spawned(ctx, {:phantom, player, i}) != [],
        do: {:despawn, {:spawned, {:phantom, player, i}}}
      )

  def on_timer({:reaction, _player}, spell, _ctx),
    do:
      [
        {:say, {:creature_id, @airman}, {:text_id, Map.fetch!(@reaction_of, spell)}}
      ] ++
        if(spell == @buzzbing_threat,
          do: [],
          else: [{:emote, {:creature_id, @airman}, @laugh, :silent}]
        )

  def on_timer({:cower, _player}, _data, _ctx),
    do: [{:emote, {:creature_id, @airman}, @cower, :silent}]

  def on_timer({:verdict, player}, @buzzbing_threat, ctx) do
    [{:say, {:creature_id, @radu}, {:text_id, @right}}] ++
      if open_step?(ctx, player, @fear_index),
        do: [
          {:advance_objective, player, @fear, 1},
          {:log, :info, "[Script] Show and Tell: #{player} divined the airman's greatest fear"}
        ],
        else: []
  end

  def on_timer({:verdict, _player}, _spell, _ctx),
    do: [{:say, {:creature_id, @radu}, {:text_id, @wrong}}]

  def on_timer({:follow, player}, _data, ctx) do
    with [captive] <- Context.spawned(ctx, {:captive, player}),
         %{position: at} <- Context.creature(ctx, captive),
         %{position: player_at} <- Context.player(ctx, player) do
      moves = follow(player, at, player_at) ++ [{:timer, {:follow, player}, @follow_ms}]

      if open_step?(ctx, player, @return_index) and airman_near(ctx, player, @return_reach) do
        {lines, state} = epilogue(ctx, player)

        {[
           {:advance_objective, player, @return, 1},
           {:log, :info, "[Script] Show and Tell: #{player} returned the buzzbing to Radu"}
         ] ++ lines ++ moves, state}
      else
        moves
      end
    else
      _ -> :ok
    end
  end

  def on_timer({:confess, _player}, _data, _ctx),
    do: [
      {:say, {:creature_id, @airman}, {:text_id, @confess}},
      {:emote, {:creature_id, @airman}, @cower, :silent}
    ]

  def on_timer({:fine_work, player}, _data, ctx) do
    {actions, state} = release(ctx, player)
    {[{:say, {:creature_id, @radu}, {:text_id, @fine_work}} | actions], state}
  end

  def on_timer({:take_info, _player}, _data, _ctx),
    do: [{:say, {:creature_id, @radu}, {:text_id, @take_info}}]

  def on_timer({:listen, player}, _data, ctx) do
    state = script_state(ctx)
    state = %{state | epilogue: MapSet.delete(state.epilogue, player)}

    if open_step?(ctx, player, @listen_index),
      do:
        {[
           {:advance_objective, player, @listen, 1},
           {:log, :info, "[Script] Show and Tell: #{player} listened to Radu"}
         ], state},
      else: {[], state}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- coming back, leaving ------------------------------------------------------------------------

  # Entering a zone (a login, and every subzone on the way): on step 3 the captive at the player's side
  # again if it is gone; on step 4 the lines after the return, if they are not under way (a restart lost
  # them).
  @impl true
  def on_enter_zone(%{guid: player, position: at}, _world_zone_id, ctx) do
    cond do
      open_step?(ctx, player, @return_index) and Context.spawned(ctx, {:captive, player}) == [] ->
        captive(player, at)

      open_step?(ctx, player, @listen_index) and
          not MapSet.member?(script_state(ctx).epilogue, player) ->
        epilogue(ctx, player)

      true ->
        :ok
    end
  end

  # The quest abandoned (or taken back): the bar, the captive and the phantoms go, the buzzbing comes back.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) when new != 1 do
    {actions, state} = release(ctx, player)

    phantoms =
      for i <- 1..@phantoms,
          Context.spawned(ctx, {:phantom, player, i}) != [],
          do: {:despawn, {:spawned, {:phantom, player, i}}}

    timers =
      for name <- [
            :ask,
            :reaction,
            :cower,
            :verdict,
            :phantoms_gone,
            :follow,
            :confess,
            :fine_work,
            :take_info,
            :listen
          ],
          do: {:cancel_timer, {name, player}}

    {[{:remove_aura, player, @project_fears} | actions] ++ phantoms ++ timers,
     %{state | epilogue: MapSet.delete(state.epilogue, player)}}
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  # The airman within `reach` of the player, or nil.
  defp airman_near(ctx, player, reach) do
    with %{position: from} <- Context.player(ctx, player) do
      ctx
      |> Context.creatures(@airman)
      |> Enum.find(&(Context.distance(&1.position, from) <= reach))
    end
  end

  # Five phantoms on a ring about the airman, each running across it and back.
  defp phantoms(player, creature_id, {x, y, z}) do
    Enum.flat_map(1..@phantoms, fn i ->
      angle = 2 * :math.pi() * i / @phantoms
      from = {x + @phantom_ring * :math.cos(angle), y, z + @phantom_ring * :math.sin(angle)}

      across =
        {x - @phantom_ring * :math.cos(angle + 0.6), y,
         z - @phantom_ring * :math.sin(angle + 0.6)}

      tag = {:phantom, player, i}

      [
        {:spawn, creature_id, from, only_for: player, tag: tag},
        {:patrol, {:spawned, tag}, [across, from], speed: @phantom_speed, mode: :cyclic}
      ]
    end)
  end

  # The captive beside `at`, leashed to the player and following them.
  defp captive(player, at) do
    tag = {:captive, player}

    [
      {:spawn, @captive, at, only_for: player, tag: tag},
      {:cast, {:spawned, tag}, @leash, player},
      {:timer, {:follow, player}, @follow_ms}
    ]
  end

  defp follow(player, {cx, cy, cz} = at, {px, py, pz} = player_at) do
    distance = Context.distance(at, player_at)

    if distance >= @recalculate_distance do
      k = @follow_distance / distance

      [
        {:move_to, {:spawned, {:captive, player}},
         {px + (cx - px) * k, py + (cy - py) * k, pz + (cz - pz) * k}, @captive_speed}
      ]
    else
      []
    end
  end

  # The lines after the return and the last step at their end; the player is marked as hearing them.
  defp epilogue(ctx, player) do
    state = script_state(ctx)

    {[
       {:timer, {:confess, player}, @confess_ms},
       {:timer, {:fine_work, player}, @fine_work_ms},
       {:timer, {:take_info, player}, @take_info_ms},
       {:timer, {:listen, player}, @listen_ms}
     ], %{state | epilogue: MapSet.put(state.epilogue, player)}}
  end

  defp script_state(ctx),
    do: Map.merge(%{caught: %{}, epilogue: MapSet.new()}, Context.state(ctx) || %{})

  # The captive goes and the caught buzzbing comes back into the player's view.
  defp release(ctx, player) do
    state = script_state(ctx)
    caught = Map.get(state.caught, player)

    actions =
      for(
        tag <- [{:captive, player}],
        Context.spawned(ctx, tag) != [],
        do: {:despawn, {:spawned, tag}}
      ) ++
        for(unit <- [caught], unit != nil, do: {:show_to, player, unit}) ++
        [{:cancel_timer, {:follow, player}}]

    {actions, %{state | caught: Map.delete(state.caught, player)}}
  end

  defmodule Airman do
    @moduledoc "The Captured Crimson Airman (17621): the illusions' bar near him on step 1 (`BezgelorWorld.Scripts.ShowAndTell`)."
    use BezgelorWorld.Script, creature: 17_621, range: 20.0

    alias BezgelorWorld.Scripts.ShowAndTell

    @impl true
    def on_enter_range(%{guid: player}, ctx) do
      if ShowAndTell.open_step?(ctx, player, 1),
        do: [{:apply_aura, player, ShowAndTell.project_fears()}],
        else: :ok
    end

    # (whatever the quest's state: a player who abandoned the quest by the airman loses the bar too)
    @impl true
    def on_exit_range(%{guid: player}, _ctx),
      do: [{:remove_aura, player, ShowAndTell.project_fears()}]
  end

  defmodule Threats do
    @moduledoc "The illusions' threats, 26718-26721, told to the quest's map script (`BezgelorWorld.Scripts.ShowAndTell`)."
    use BezgelorWorld.Script, spell: [26_718, 26_719, 26_720, 26_721]

    @impl true
    def on_cast(player, spell4_id, _targets, _ctx),
      do: [{:signal, :map, :threat, %{player: player, spell: spell4_id}}]
  end

  defmodule Capture do
    @moduledoc """
    The Buzzbing Capture Device, 26751, a quest zone ability (`BezgelorWorld.Quest.ZoneAbilities`): its
    script uses the buzzbing the cast found (step 2, 6606, as the ability's own use would) and tells the
    quest's map script (`BezgelorWorld.Scripts.ShowAndTell`), which puts the captive in its place.
    """
    use BezgelorWorld.Script, spell: 26_751

    @impl true
    def on_cast(player, _spell4_id, targets, _ctx),
      do:
        Enum.map(targets, &{:use_unit, player, &1}) ++
          [{:signal, :map, :captured, %{player: player, targets: targets}}]
  end
end
