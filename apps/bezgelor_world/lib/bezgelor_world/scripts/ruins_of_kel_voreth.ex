defmodule BezgelorWorld.Scripts.RuinsOfKelVoreth do
  @moduledoc """
  The Ruins of Kel Voreth (world 1336, a dungeon): what the bosses' encounter
  scripts (`ruins-of-kel-voreth.json`, `Script.Encounter`) do not do by
  themselves. Runs once per instance. Research and the label of every value:
  `docs/research/2026-10-12-kel-voreth.md`, `docs/dungeons/ruins-of-kel-voreth.md`.

    * starts public event 161 "Forging an Armageddon" and leaves its briefing
      (objective 1695) Active: the Comm Call is not played here, and the receiver's activation
      prerequisite 19203 holds while 1695 is Active (value 1, PublicEventStatus Active). Completing
      it on entry turned the hand-in off (designed-values.md, Ruins of Kel Voreth);
    * the hand-in of the Dominion quest [Dungeon] Into the Flames (9446): its receiver, the Toric Antevian
      hologram (Creature2 47082, `questIdReceive00` 9446), stands at the quest's receiver location
      (WorldLocation2 45073, in this world). It had no spawn here, only one at the alternate location in
      Auroria (`designed_spawns.json`), where it cannot be used: its activate and anim-state prerequisite
      19203 is this event's objective 1695 Active (GitHub #1948);
    * the doors (`doors` of the instance data): the Act 2 gate, bound to the
      map's door prop it stands for (`active_prop_id`), opens when Grond is
      down, the Drokk door closes behind the group while Drokk is engaged, the
      forcefield after Drokk opens when he is down;
    * Grond's **Bone Cages**: the cages stand in the Blood Pit from the start (a community tester's report
      of retail) and stay, at the retail places of the instance data (`bone_cages` of the
      `grond` encounter: the Jabbithole archive's sightings of Creature2 54294); a player or a flea within 2.5 m of a cage is clamped (Bone Clamp
      40784: stun 3.5 s) and the cage is spent for 25 s. A ready cage lies in the ground; it springs up
      when it clamps and stands until it is ready again. After the veteran
      enrage the cages stay spent until a reset. A player caught while Grond is engaged fails challenge 975;
    * the exo-lab **Phase Blast** (Eldan ruins): every 25 s, while the Eldan
      Phase Monitors are not all disabled (objective 459), a blast is aimed at a
      player near a blaster; being hit fails challenge 847;
    * the **challenges** of the event: a death fails 845, a Phase Blast that hit a
      player 847, a Homing Barrage hit while Drokk is engaged 976, a Sphere of Primal
      Fire reaching Trogun 977 (signal `trogun_stack`); each loss is an
      `encounter.mechanic` game event;
    * **Trogun's death** (signal `boss_down`) completes his objective, earns the
      timer bonus 3202 when within 40 minutes of the zone loading and completes the
      event; `instance.completed` is emitted per player when the event ends (medal
      by points, `Definitions`: event 161).
  """
  use BezgelorWorld.Script, map: 1336

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorData.Instances
  alias BezgelorWorld.Scripts.Expedition

  require Logger

  @event 161
  @timer_bonus 3202
  @bonus_minutes 40

  @deathless 845
  @dodging 847
  @bone_dancing 975
  @sky_falling 976
  @trogun_man 977

  # Grond's arena (WorldLocation2 25145); the cages come from the instance data, the ring
  # is only the fallback for data without `bone_cages` (guess).
  @arena {195.41, -899.36, 225.65}
  @cage_radius 38.0
  @cage_count 8
  @world 1336
  @cage 54294
  @cage_reach 2.5
  @cage_respawn_ms 25_000
  @cage_poll_ms 500
  # The cage's model (PRP_Bones_EnvironmentHazard_Trap_000): Default_Ready (151) is the trap lying in
  # the ground, Default_Birth (1334, 1.2 s) springs it up, Default_Stand (150) stands. Emote 157 holds
  # 151 (StandState 7), emote 276 plays 1334 (Emotes.tbl); a community tester: the cages lie in the ground.
  @cage_buried 157
  @cage_spring 276
  @cage_spring_ms 1_200
  @bone_clamp 40_784
  @fleas [33_837, 56_485]
  # The Blood Pit's ring (gladiators, necromancers, their slaves; normal and veteran ids). When objective 445 is
  # done (three of them down) the rest leave the arena and go (a community tester's report of retail); they walk to
  # the top of the stairs out of the pit (a tester's /loc), and are gone when they get there.
  @pit_ring [51_068, 51_069, 50_991, 50_992] ++ Enum.to_list(37_119..37_128)
  @pit_exit {264.21, -887.47, 292.66}
  @pit_walk 7.0
  # Grond waits behind his gate (32778) from the start, passive and invulnerable (his spawn in the instance data: a
  # tester's /loc); when 445 is done the gate opens and he walks into the middle of the arena (WL25145), where he is
  # an ordinary boss again (a community tester's report of retail: in about 10 s).
  # The show fight of the ring (a community tester, retail): about every 30 s a gladiator swings Mighty Swing at his
  # slaves; they fly back, lose some health, have it back at once and come in again. The swing is the spell's
  # animation and telegraph only (the slaves are spared); the flight is the script's.
  @pit_gladiators [51_068, 51_069]
  @pit_slaves Enum.to_list(37_119..37_128)
  @pit_swing 49_913
  @pit_swing_ms 2_000
  @pit_swing_every 30_000
  @pit_knock 5.0
  @pit_knock_speed 15.0
  @pit_back_speed 3.0
  @grond [32_534, 32_535]
  @grond_gate 32_778
  @arena {195.41, -899.36, 225.65}
  @grond_walk_ms 10_000

  @blasters [33_090, 33_091]
  @blast_spell 36_864
  @blast_every_ms 25_000
  @blast_range 60.0
  @hazard 56_572
  @hostile 691

  @homing_barrage 39_342
  @phase_blast 36_864
  @trogun_objective 449
  @challenges [845, 847, 975, 976, 977]

  # The Toric Antevian hologram (47082), receiver of [Dungeon] Into the Flames (9446), at its receiver
  # location (WorldLocation2 45073).
  @flames_receiver 47_082
  @flames_receiver_at {112.02, -873.84, 58.15}

  @doc "The dungeon's public event."
  def public_event, do: @event

  @doc "Where the receiver of [Dungeon] Into the Flames stands: `{creature_id, position}`."
  def flames_receiver, do: {@flames_receiver, @flames_receiver_at}

  @impl true
  def on_load(ctx) do
    instance = Context.instance(ctx)
    difficulty = (instance && instance[:difficulty]) || 0

    state = %{
      difficulty: difficulty,
      started_at: Context.now(ctx),
      lost: MapSet.new(),
      deaths: 0,
      complete: false,
      cages_up: true,
      grond: false,
      enraged: false,
      spent: MapSet.new(),
      drokk: false,
      defenses_down: false
    }

    # (the Blood Pit gate 32777 is not spawned: see the instance data)
    doors = for d <- doors(), d["creature_id"] != 32_777, do: door_spawn(d)
    # (Grond, the event's phase 1 spawn, waits behind his gate until the pit is cleared)
    grond =
      Expedition.phase_actions(1336, 1, if(difficulty == 1, do: :veteran, else: :normal)) ++
        [{:set_flags, {:spawned, :phase_1}, %{passive: true, invulnerable: true}}]

    {[
       {:public_event, :start, @event},
       # (designed) the briefing objective (1695) stays Active: the receiver's activation needs it Active
       {:timer, :blast, @blast_every_ms},
       # (the Bone Cages stand in the Blood Pit from the start: a community tester's report of retail)
       {:timer, :cage_poll, @cage_poll_ms},
       {:timer, :pit_show, 3_000},
       {:spawn, @flames_receiver, @flames_receiver_at, %{tag: :flames_receiver, faction: 170}},
       {:log, :info, "Ruins of Kel Voreth started (difficulty #{difficulty}, #{inspect(instance && instance.owner)})"}
     ] ++ doors ++ [door(34_155, :open)] ++ grond ++ cage_actions(), state}
  end

  # -- signals from the encounters and the sub-scripts -----------------------------------------

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), boss(data), state(ctx), ctx)

  defp boss(%{"boss" => boss}), do: boss
  defp boss(%{boss: boss}), do: to_string(boss)
  defp boss(_), do: nil

  defp signal("boss_engaged", "grond", state, ctx) do
    mechanic(ctx, "bone_cages", "grond")
    {[], %{state | grond: true}}
  end

  # The cages stay in the pit; after a reset they are all ready again (also after the veteran enrage).
  defp signal("boss_reset", "grond", state, _ctx) do
    {Enum.map(state.spent, &bury/1),
     %{state | grond: false, enraged: false, spent: MapSet.new()}}
  end

  defp signal("boss_down", "grond", state, _ctx), do: {[door(32_779, :open)], %{state | grond: false}}

  defp signal("grond_enrage", _boss, state, _ctx), do: {[], %{state | enraged: true}}

  defp signal("boss_engaged", "drokk", state, ctx) do
    mechanic(ctx, "drokk_door_closed", "drokk")
    {[door(34_155, :close)], %{state | drokk: true}}
  end

  defp signal("boss_reset", "drokk", state, _ctx),
    do: {[door(34_155, :open)], %{state | drokk: false}}

  defp signal("boss_down", "drokk", state, _ctx),
    do: {[door(34_155, :open), door(54_221, :open)], %{state | drokk: false}}

  defp signal("pit_cleared", _boss, state, ctx) do
    leaving =
      for id <- @pit_ring, c <- Context.creatures(ctx, id), not c.in_combat?, do: c

    actions =
      Enum.flat_map(leaving, fn c ->
        ms = round(Context.distance(c.position, @pit_exit) / @pit_walk * 1000) + 1_000

        [
          {:set_flags, c.guid, %{passive: true}},
          {:move_to, c.guid, @pit_exit, @pit_walk},
          {:timer, {:pit_gone, c.guid}, ms}
        ]
      end)

    {[door(@grond_gate, :open)] ++ grond_enters(ctx) ++ actions,
     Map.put(state, :pit_cleared, true)}
  end

  defp signal("trogun_stack", _boss, state, ctx), do: fail(state, @trogun_man, "primal fire reached Trogun", ctx)

  defp signal("boss_down", "trogun", state, ctx), do: finish(state, ctx)
  defp signal("defenses_down", _boss, state, _ctx), do: {[{:despawn, {:spawned, :blast}}], %{state | defenses_down: true}}
  defp signal(_name, _boss, _state, _ctx), do: :ok

  # -- timers --------------------------------------------------------------------------------

  @impl true
  def on_timer(:cage_poll, _data, ctx) do
    state = state(ctx)

    if state.cages_up do
      {actions, state} = cage_check(state, ctx)
      {actions ++ [{:timer, :cage_poll, @cage_poll_ms}], state}
    end
  end

  def on_timer({:cage_ready, guid}, _data, ctx) do
    state = state(ctx)
    if state.enraged,
      do: :ok,
      else: {[bury(guid)], %{state | spent: MapSet.delete(state.spent, guid)}}
  end

  # Sprung: it stands until it is ready again.
  def on_timer({:cage_up, guid}, _data, ctx) do
    if MapSet.member?(state(ctx).spent, guid), do: [{:stand_state, guid, 3, 0, :held}], else: :ok
  end

  def on_timer(:blast, _data, ctx) do
    state = state(ctx)
    again = [{:timer, :blast, @blast_every_ms}]

    cond do
      state.defenses_down -> :ok
      true -> blast(ctx) ++ again
    end
  end

  def on_timer(:blast_gone, _data, _ctx), do: [{:despawn, {:spawned, :blast}}]

  # The show fight starts: each gladiator's first swing at its own time within the first 30 s.
  def on_timer(:pit_show, _data, ctx) do
    for id <- @pit_gladiators,
        g <- Context.creatures(ctx, id),
        do: {:timer, {:pit_swing, g.guid}, Enum.random(0..(@pit_swing_every - 5_000))}
  end

  # A gladiator swings at his slaves (while the pit is not cleared and nobody fights him).
  def on_timer({:pit_swing, guid}, _data, ctx) do
    with false <- Map.get(state(ctx), :pit_cleared, false),
         %{alive?: true, in_combat?: false} <- Context.creature(ctx, guid) do
      again = {:timer, {:pit_swing, guid}, @pit_swing_every + Enum.random(-3_000..3_000)}

      case slaves_of(ctx, guid) do
        [] ->
          [again]

        slaves ->
          spared = Enum.map(slaves, & &1.guid)

          [
            {:cast, guid, @pit_swing, :self, hold_facing: true, spared: spared},
            {:timer, {:pit_knock, guid}, @pit_swing_ms},
            again
          ]
      end
    else
      _ -> :ok
    end
  end

  # The swing lands: the slaves fly back from him and lose some health.
  def on_timer({:pit_knock, guid}, _data, ctx) do
    with %{position: {gx, _, gz}} <- Context.creature(ctx, guid) do
      Enum.flat_map(slaves_of(ctx, guid), fn s ->
        {hx, hy, hz} = home = s.spawn_position || s.position
        {dx, dz} = {hx - gx, hz - gz}
        len = max(:math.sqrt(dx * dx + dz * dz), 0.1)
        to = {hx + dx / len * @pit_knock, hy, hz + dz / len * @pit_knock}
        back_ms = round(@pit_knock / @pit_knock_speed * 1000) + 700

        [
          {:move_to, s.guid, to, @pit_knock_speed},
          {:set_health, s.guid, {:pct, 80}},
          {:timer, {:pit_back, s.guid, guid, home}, back_ms}
        ]
      end)
    end
  end

  # Health back at once; the slave comes in again and faces his gladiator.
  def on_timer({:pit_back, slave, guid, home}, _data, ctx) do
    with %{alive?: true, in_combat?: false, position: at} <- Context.creature(ctx, slave),
         %{position: gladiator} <- Context.creature(ctx, guid) do
      ms = round(Context.distance(at, home) / @pit_back_speed * 1000) + 300

      [
        {:set_health, slave, {:pct, 100}},
        {:move_to, slave, home, @pit_back_speed},
        {:timer, {:pit_face, slave, gladiator}, ms}
      ]
    else
      _ -> :ok
    end
  end

  def on_timer({:pit_face, slave, gladiator}, _data, ctx) do
    case Context.creature(ctx, slave) do
      %{alive?: true, in_combat?: false} -> [{:face, slave, gladiator}]
      _ -> :ok
    end
  end

  # Grond is in the arena: an ordinary boss there (it is his home now; he goes for the nearest player).
  def on_timer({:grond_in, guid}, _data, _ctx),
    do: [{:set_flags, guid, %{passive: false, invulnerable: false}}, {:settle, guid}]

  # A creature of the Blood Pit's ring that left the arena: gone (unless a player caught it on its way).
  def on_timer({:pit_gone, guid}, _data, ctx) do
    case Context.creature(ctx, guid) do
      %{in_combat?: false} -> [{:despawn, guid}]
      _ -> :ok
    end
  end
  def on_timer(_name, _data, _ctx), do: :ok

  # -- challenges ----------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player}, _killer, ctx) do
    state = %{state(ctx) | deaths: state(ctx).deaths + 1}
    {actions, state} = fail(state, @deathless, "a player died", ctx)
    {actions, state}
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # Challenges from the spells creatures cast (the zone's `on_creature_spell`): a Homing
  # Barrage that hit a player while Drokk is engaged, a Phase Blast that hit one.
  @impl true
  def on_creature_spell(_caster, spell4_id, hit, ctx) do
    state = state(ctx)
    players = Enum.filter(hit, &(Context.player(ctx, &1) != nil))

    cond do
      players == [] -> :ok
      spell4_id == @phase_blast -> fail(state, @dodging, "hit by the exo-lab defenses", ctx)
      spell4_id == @homing_barrage and state.drokk -> fail(state, @sky_falling, "hit by Homing Barrage", ctx)
      true -> :ok
    end
  end

  # -- the end: Trogun down ------------------------------------------------------------------------

  defp finish(state, ctx) do
    elapsed = now(ctx) - state.started_at
    in_time? = elapsed <= @bonus_minutes * 60_000

    Logger.info(
      "[Dungeon] Ruins of Kel Voreth cleared in #{div(elapsed, 1000)} s (timer bonus #{in_time?}, #{state.deaths} deaths)",
      zone_id: elem(Context.zone(ctx), 0)
    )

    # (the timer bonus first: with the other bosses down, Trogun's objective is the last required one and ends the event by
    # itself, after which nothing can be advanced; found by the five-character run, `e2e/kel_voreth_group_session_test.exs`)
    actions =
      if(in_time?, do: [{:public_event, :advance, @event, @timer_bonus, 1}], else: []) ++
        ensure(ctx, @trogun_objective) ++
        [{:public_event, :complete, @event, :success}, {:cancel_timers}]

    {actions, %{state | complete: true}}
  end

  # A main objective done whatever the order the group took: activated if it wasn't, then completed.
  defp ensure(ctx, objective) do
    case objective_status(ctx, objective) do
      :succeeded -> []
      :active -> [{:public_event, :advance, @event, objective, 1}]
      _ -> [{:public_event, :activate, @event, objective}, {:public_event, :advance, @event, objective, 1}]
    end
  end

  defp objective_status(ctx, objective) do
    with %{} = event <- BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event],
         %{status: status} <- event.objectives[objective],
         do: status,
         else: (_ -> nil)
  end

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    s = state(ctx)
    {world, _} = Context.zone(ctx)
    event = BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event]
    points = if event, do: BezgelorWorld.PublicEvent.medal_points(event), else: 0
    medal = if event && result == :success, do: BezgelorWorld.PublicEvent.medal_tier(event, 0), else: 0
    won = MapSet.difference(MapSet.new(@challenges), s.lost) |> MapSet.size()

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: world,
        difficulty: Encounter.difficulty(ctx),
        duration_s: div(now(ctx) - s.started_at, 1000),
        medal: medal,
        medal_points: points,
        deaths: s.deaths,
        challenges: won,
        outcome: to_string(result)
      })
    end

    Logger.info("[Dungeon] Ruins of Kel Voreth event finished: #{result}, medal #{medal} (#{points} points), #{s.deaths} deaths", zone_id: world)

    # A run that came in by the group finder is over: MatchFinished to the members (a no-op for a run by command).
    [{:match, :finish, if(result == :success, do: :success, else: :failure)}, {:cancel_timers}]
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # A medal objective lost (once): the event fails the objective, the stream hears of it.
  defp fail(state, objective, reason, ctx) do
    if MapSet.member?(state.lost, objective) or state.complete do
      {[], state}
    else
      {world, _} = Context.zone(ctx)
      Logger.info("[Dungeon] Ruins of Kel Voreth: challenge #{objective} lost: #{reason}", zone_id: world)

      Bezgelor.Events.emit(:encounter_mechanic, %{
        character_id: nil,
        name: "Ruins of Kel Voreth",
        mechanic: "challenge #{objective}",
        outcome: "failed"
      })

      {[{:public_event, :fail, @event, objective}], %{state | lost: MapSet.put(state.lost, objective)}}
    end
  end

  defp mechanic(ctx, mechanic, boss) do
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: boss, mechanic: mechanic, outcome: "fired"})
    ctx
  end

  # -- Grond's Bone Cages ----------------------------------------------------------------------

  defp cage_actions do
    [
      {:spawn, @cage, cage_points(), tag: :cages, faction: @hostile},
      # (untargetable: a player's attacks pass it by; a community tester saw player damage spring the traps)
      {:set_flags, {:spawned, :cages},
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:auto_attack, {:spawned, :cages}, false},
      {:stand_state, {:spawned, :cages}, 7, @cage_buried, :held}
    ]
  end

  defp bury(cage), do: {:stand_state, cage, 7, @cage_buried, :held}

  @doc """
  The cage positions: `bone_cages.positions` of the `grond` encounter in the instance data
  (retail sightings), else a ring of eight in the arena (guess).
  """
  def cage_points do
    case data_cage_points() do
      [_ | _] = points -> points
      _ -> ring_points()
    end
  end

  defp data_cage_points do
    encounters = (Instances.for_world(@world) || %{})["encounters"] || []

    with %{"bone_cages" => %{"positions" => positions}} <- Enum.find(encounters, &(&1["id"] == "grond")) do
      for [x, y, z] <- positions, do: {x * 1.0, y * 1.0, z * 1.0}
    else
      _ -> []
    end
  end

  defp ring_points do
    {cx, cy, cz} = @arena

    for i <- 0..(@cage_count - 1) do
      angle = :math.pi() / 8 + 2 * :math.pi() * i / @cage_count
      {cx + @cage_radius * :math.cos(angle), cy, cz + @cage_radius * :math.sin(angle)}
    end
  end

  defp cage_check(state, ctx) do
    cages =
      for guid <- Context.spawned(ctx, :cages),
          not MapSet.member?(state.spent, guid),
          %{position: position} <- [Context.creature(ctx, guid)],
          do: {guid, position}

    caught = for {cage, position} <- cages, victim <- victims(ctx, position), do: {cage, victim}
    caught = Enum.uniq_by(caught, fn {cage, _} -> cage end)

    Enum.reduce(caught, {[], state}, fn {cage, {kind, guid}}, {actions, state} ->
      mechanic(ctx, "bone_cage_" <> Atom.to_string(kind), "grond")
      state = %{state | spent: MapSet.put(state.spent, cage)}
      respawn = if state.enraged, do: [], else: [{:timer, {:cage_ready, cage}, @cage_respawn_ms}]
      clamp = [
        {:apply_aura, guid, @bone_clamp, cage},
        {:stand_state, cage, 7, @cage_spring, :held},
        {:timer, {:cage_up, cage}, @cage_spring_ms}
      ]

      # (the challenge belongs to Grond's fight: a cage stepped into before or after it clamps, nothing more)
      engaged? = state.grond

      case kind do
        :player when engaged? ->
          {lost, state} = fail(state, @bone_dancing, "a player was trapped in a bone cage", ctx)
          {actions ++ clamp ++ lost ++ respawn, state}

        :player ->
          {actions ++ clamp ++ respawn, state}

        :flea ->
          {actions ++ clamp ++ respawn, state}
      end
    end)
  end

  defp victims(ctx, position) do
    players = for p <- Context.players_in_range(ctx, position, @cage_reach), do: {:player, p.guid}

    fleas =
      for id <- @fleas, c <- Context.creatures(ctx, id), Context.distance(c.position, position) <= @cage_reach, do: {:flea, c.guid}

    Enum.take(players ++ fleas, 1)
  end

  # -- the exo-lab defenses ----------------------------------------------------------------------

  defp blast(ctx) do
    blasters = Enum.flat_map(@blasters, &Context.creatures(ctx, &1))

    targets =
      for p <- Context.players(ctx), p.alive?, Enum.any?(blasters, &(Context.distance(&1.position, p.position) <= @blast_range)), do: p

    case targets do
      [] ->
        []

      _ ->
        target = Enum.random(targets)
        level = (Context.instance(ctx) || %{})[:difficulty] |> then(&if(&1 == 1, do: 50, else: 25))

        [
          {:spawn, @hazard, target.position, tag: :blast, level: level, faction: @hostile},
          {:set_flags, {:spawned, :blast}, %{passive: true, stationary: true, invulnerable: true}},
          {:auto_attack, {:spawned, :blast}, false},
          {:cast, {:spawned, :blast}, @blast_spell, {:spawned, :blast}},
          # (Phase Blast: a 20 s cast)
          {:timer, :blast_gone, 20_500}
        ]
    end
  end

  # A gladiator's slaves: the ring's slaves within 4 m of where he stands, alive and not fighting.
  defp slaves_of(ctx, guid) do
    case Context.creature(ctx, guid) do
      %{position: at} = g ->
        home = g.spawn_position || at

        for id <- @pit_slaves,
            s <- Context.creatures(ctx, id),
            not s.in_combat?,
            Context.distance(s.spawn_position || s.position, home) <= 4.0,
            do: s

      _ ->
        []
    end
  end

  defp grond_enters(ctx) do
    Enum.flat_map(for(id <- @grond, c <- Context.creatures(ctx, id), do: c), fn c ->
      speed = max(Context.distance(c.position, @arena) / (@grond_walk_ms / 1000), 1.0)
      [{:move_to, c.guid, @arena, speed}, {:timer, {:grond_in, c.guid}, @grond_walk_ms + 500}]
    end)
  end

  # -- the doors ---------------------------------------------------------------------------------

  defp doors do
    case Instances.for_world(1336) do
      %{"doors" => doors} -> doors
      _ -> []
    end
  end

  defp door(id, state), do: {:door, {:spawned, {:door, id}}, state}

  # The Drokk door stands open until the fight; the others are closed. A door unit with no model stands in for a
  # door the client draws itself (`active_prop_id`, the map prop): unbound, that prop stays shut whatever the unit says.
  defp door_spawn(%{"creature_id" => id, "position" => [x, y, z]} = d) do
    prop = if is_integer(d["active_prop_id"]), do: [active_prop_id: d["active_prop_id"]], else: []
    {:spawn, id, {x / 1, y / 1, z / 1}, [door: true, tag: {:door, id}, yaw: (d["yaw"] || 0) / 1 * :math.pi() / 180] ++ prop}
  end
end

defmodule BezgelorWorld.Scripts.RuinsOfKelVoreth.Event do
  @moduledoc """
  Public event 161 of the Ruins of Kel Voreth: when three of the Blood Pit's
  gladiators and necromancers are down (phase 1) Grond's gate opens and he walks
  in from behind it, and the rest leave the arena (the map script's
  `pit_cleared`); the exo-lab defenses stop when the five Eldan Phase Monitors
  are disabled.
  """
  use BezgelorWorld.Script, public_event: 161

  @impl true
  def on_public_event_phase(1, _ctx) do
    # (Grond, spawned behind his gate at load, comes in; the rest of the Blood Pit's ring leaves the arena)
    [{:signal, :map, :pit_cleared, nil}]
  end

  def on_public_event_phase(_phase, _ctx), do: :ok

  @impl true
  def on_objective_status(459, 5, _ctx), do: [{:signal, :map, :defenses_down, nil}]
  def on_objective_status(_objective, _count, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.RuinsOfKelVoreth.BombshellConstruct do
  @moduledoc "Drokk's Bombshell Constructs (35538, veteran 56497): detonate (Spell4 39303: 16 m, 6 s cast) a moment after they appear."
  use BezgelorWorld.Script, creature: [35_538, 56_497]

  @detonate 39_303

  @impl true
  def on_add_to_map(_ctx), do: [{:timer, :boom, 2_000}]

  @impl true
  def on_timer(:boom, _data, _ctx), do: [{:cast, :self, @detonate, :self}, {:timer, :gone, 6_800}]
  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.RuinsOfKelVoreth.DestructoConstruct do
  @moduledoc "Drokk's Destructo Constructs (35424, veteran 56496): chase their fixated player and Self-Destruct (Spell4 39202, 7 m) when they reach one."
  use BezgelorWorld.Script, creature: [35_424, 56_496]

  alias BezgelorWorld.Script.{Context, Encounter}

  @self_destruct 39_202
  @reach 5.0
  @poll_ms 400

  @impl true
  def on_add_to_map(_ctx), do: [{:timer, :poll, @poll_ms}]

  @impl true
  def on_timer(:poll, _data, ctx) do
    case Context.owner(ctx) do
      %{position: position, alive?: true} ->
        case Context.players_in_range(ctx, position, @reach) do
          [_ | _] -> [{:cast, :self, @self_destruct, :self}, {:timer, :gone, 700}]
          [] -> [{:timer, :poll, @poll_ms}]
        end

      _ ->
        :ok
    end
  end

  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.RuinsOfKelVoreth.EnslavementUnit do
  @moduledoc "Drokk's Enslavement Units (35418, 35419, 35535, 35536): killing one frees everyone from the tether (Enslave 39274)."
  use BezgelorWorld.Script, creature: [35_418, 35_419, 35_535, 35_536]

  @tether 39_274

  @impl true
  def on_death(_killer, _ctx), do: [{:remove_aura, :players, @tether}]
end

defmodule BezgelorWorld.Scripts.RuinsOfKelVoreth.SphereOfPrimalFire do
  @moduledoc """
  Trogun's Spheres of Primal Fire (Creature2 53854), summoned by Forgemaster's
  Call: they roll to Trogun. A player within 2.5 m catches one and gets
  Essence of Primal Fire (58770: +5% assault and support); a sphere that
  reaches Trogun stacks the essence on him (challenge 977 "Trogun Man!" is lost
  through the map script's `trogun_stack` signal).
  """
  use BezgelorWorld.Script, creature: 53_854

  alias BezgelorWorld.Script.{Context, Encounter}

  @essence 58_770
  @trogun [32_531, 32_533]
  @catch_reach 2.5
  @hit_reach 3.0
  @speed 7.0
  @poll_ms 300

  @impl true
  def on_add_to_map(ctx) do
    case trogun(ctx) do
      %{position: position} -> [{:set_flags, :self, %{passive: true}}, {:move_to, :self, position, @speed}, {:timer, :poll, @poll_ms}]
      nil -> [{:despawn, :self}]
    end
  end

  @impl true
  def on_timer(:poll, _data, ctx) do
    with %{position: position} <- Context.owner(ctx) do
      case {Context.players_in_range(ctx, position, @catch_reach), trogun(ctx)} do
        {[player | _], _} ->
          [{:apply_aura, player.guid, @essence}, {:despawn, :self}]

        {[], %{guid: boss, position: boss_position}} ->
          if Context.distance(position, boss_position) <= @hit_reach,
            do: [{:apply_aura, boss, @essence}, {:signal, :map, :trogun_stack, nil}, {:despawn, :self}],
            else: [{:move_to, :self, boss_position, @speed}, {:timer, :poll, @poll_ms}]

        _ ->
          [{:despawn, :self}]
      end
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp trogun(ctx), do: Enum.find_value(@trogun, &List.first(Context.creatures(ctx, &1)))
end
