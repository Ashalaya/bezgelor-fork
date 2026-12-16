defmodule BezgelorWorld.Scripts.ProtogamesAcademy.Wrathbone do
  @moduledoc """
  Wrathbone (objective 4346; Creature2 67944 / 71226): the encounter block in `protogames-academy.json`
  (phases, rotation, the transitions' casts and spawns) plus what data cannot say. Research:
  `docs/dungeons/protogames-academy.md`, `docs/research/2026-10-12-protogames-academy.md`.

    * **Ground and Pound** (a 30 s channel; veteran 15 s): the module opens its interrupt armor (2, veteran 5; Spell4
      81837) for the channel only; an interrupt that gets through stops it.
    * **Magma Rock**: he throws it himself (a 5 s wind-up) at a unit in front of him on the way to a player, at most
      8 m away; where it lands it shatters into eight Magma Shards with their circles at once (68095 units that fly
      outward: `Scripts.ProtogamesAcademy.Shrapnel`). Challenge 4487.
    * **Transitions** (66%: Elemental Swarm; 33%: Meteor Storm, veteran Elemental Storm): the phases' `on_enter` actions
      shield him and cast; "Wrathbone will now jump to the middle of the combat space" (patch 2015-09-29): he runs
      to where he spawned (the middle of the arena). The Flamelings of the swarm
      (`Scripts.ProtogamesAcademy.Flameling`) end the shield early when they are all dead, and detonate if they live when it
      ends.
    * **Inevitable Destruction** (12%): an 18 s cast; a Summoned Bomb (68079) falls on every player and goes off
      when the cast ends (Detonate 76994), and he is then Growing Weary (83872: more damage taken).

  Signals to the map script: `boss_engaged` / `boss_reset` / `boss_down` (the JSON's).
  """
  use BezgelorWorld.Script.Encounter

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.ProtogamesAcademy.Shrapnel

  @gp [76_742, 82_381]
  # the rock lands when the 5 s cast of Magma Rock (76999) on its unit ends (77000 -> 77003 at once), and shatters
  # there and then: the shards come with their circles at the impact (a tester on retail footage, 2026-12-10)
  @rock_ms 5_000
  @rock_cast 76_999
  # how far in front of him the rock lands at most (guess: a tester on retail footage, 2026-12-10: in front of him)
  @throw_m 8.0
  @shard_ms 10_500
  # The eight shard circles Magma Rock's landing (77003) proxies at the units it hits (derived: its Proxy rows, 77004
  # "Sharpnel 0" to 77030 "Sharpnel 315"). The shards hold them on themselves (`Shrapnel`), so the rock does not cast
  # them (`scripted_proxies`): cast at a player, a circle stayed on them as an endless aura (playtest, 2026-12-16).
  @circles [77_004, 77_018, 77_020, 77_022, 77_024, 77_026, 77_028, 77_030]
  @bomb 68_079
  @bomb_faction 1322

  @impl true
  def on_load(ctx),
    do:
      Encounter.chain(super(ctx), ctx, fn ctx ->
        {[{:set_flags, :self, %{scripted_proxies: @circles}}], Map.merge(state(ctx), %{gp: false})}
      end)

  @impl true
  def on_timer({:ability, index} = name, data, ctx) do
    ability = Enum.at(args(ctx).abilities, index)
    result = super(name, data, ctx)

    case ability && ability.name do
      "Ground and Pound" -> ground_and_pound(ctx, result)
      "Magma Rock" -> rock(ctx, result)
      "Inevitable Destruction" -> destruction(ctx, result)
      _ -> result
    end
  end

  def on_timer(:gp_end, _data, ctx), do: {[{:set_interrupt_armor, :self, -1}], %{state(ctx) | gp: false}}

  def on_timer({:shards, {x, y, z}}, _data, ctx) do
    cfg = args(ctx).extra["shards"]
    owner = Context.owner(ctx) || %{}
    level = owner[:level]
    # on his side: with faction 682 the shards' circles hurt him too (2026-12-09)
    opts = [tag: "shards", count: 1, faction: owner[:faction] || 682] ++ if(level, do: [level: level], else: [])

    # each shard faces away from the landing point: it flies along that facing (`Shrapnel`)
    for n <- 0..(cfg["count"] - 1) do
      a = 2 * :math.pi() * n / cfg["count"]
      {:spawn, cfg["creature"], {x + 2.0 * :math.cos(a), y, z + 2.0 * :math.sin(a)}, opts ++ [yaw: Shrapnel.yaw_for(a)]}
    end ++ [{:timer, :shards_gone, @shard_ms}]
  end

  def on_timer(:shards_gone, _data, _ctx), do: [{:despawn, {:spawned, "shards"}}]

  def on_timer(:detonate, _data, ctx) do
    cfg = args(ctx).extra["burn_down"]

    if state(ctx).phase == nil,
      do: :ok,
      else: [{:cast, {:spawned, "bombs"}, cfg["detonate"], :self}, {:apply_aura, :self, cfg["weary"]}, {:timer, :bombs_gone, 900}]
  end

  def on_timer(:bombs_gone, _data, _ctx), do: [{:despawn, {:spawned, "bombs"}}]
  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # "He jumps to the middle of the combat space" after a phase transition.
  @impl true
  def on_signal(:phase, id, ctx), do: super(:phase, id, ctx)
  def on_signal(name, data, ctx) when is_binary(name), do: on_signal(String.to_atom(name), data, ctx)

  def on_signal(:leap, _data, ctx) do
    case Context.owner(ctx) do
      %{spawn_position: {_, _, _} = middle} -> [{:move_to, :self, middle, args(ctx).extra["leap_speed"] || 60.0}]
      _ -> :ok
    end
  end

  # A Flameling died: with the last one the swarm is over and so is the shield.
  def on_signal(:flameling_down, %{guid: guid}, ctx) do
    if state(ctx).phase == "S1" do
      alive =
        ctx
        |> Context.spawned("flamelings")
        |> Enum.reject(&(&1 == guid))
        |> Enum.count(&match?(%{alive?: true}, Context.creature(ctx, &1)))

      if alive == 0, do: Encounter.on_signal(:phase, "P2", ctx), else: :ok
    else
      :ok
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    if state(ctx).gp and Enum.any?(spell4_ids, &(&1 in @gp)) do
      Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: args(ctx).name, mechanic: "ground_and_pound", outcome: "interrupted"})
      {[{:cancel_timer, :gp_end}, {:set_interrupt_armor, :self, -1}], %{state(ctx) | gp: false}}
    else
      :ok
    end
  end

  @impl true
  def on_evade(ctx), do: Encounter.chain(super(ctx), ctx, &reset/1)

  @impl true
  def on_death(killer, ctx), do: Encounter.chain(super(killer, ctx), ctx, &reset/1)

  defp reset(ctx), do: {[{:cancel_timer, :detonate}], %{state(ctx) | gp: false}}

  defp ground_and_pound(ctx, result) do
    if Enum.any?(actions_of(result), &match?({:cast, :self, id, _} when id in @gp, &1)) do
      cfg = args(ctx).extra["ground_and_pound"]
      Encounter.chain(result, ctx, fn ctx -> {[{:set_interrupt_armor, :self, cfg["armor"]}, {:timer, :gp_end, cfg["channel_ms"] + 300}], %{state(ctx) | gp: true}} end)
    else
      result
    end
  end

  # Where each rock lands, the shards follow. He throws it himself (Magma Rock 76999, his 5 s wind-up: he takes the
  # rock, swings it up and slams it down) at the rock's unit, which stands in front of him on the way to the player the
  # ability chose: its circle (TelegraphDamage 14202, placed on the cast's target) and the landing (77000 -> 77003 on
  # the primary target) come there (derived: Spell4Effects of 76999 and 77000; a tester on retail footage,
  # 2026-12-10: the rock lands in front of him, and on impact it shatters into shards with their circles at once).
  # During Ground and Pound's channel the unit casts it, as before, so the channel is not broken.
  defp rock(ctx, result) do
    me = Context.owner(ctx) || %{}
    throw? = not state(ctx).gp and match?({_, _, _}, me[:position])

    result =
      if throw?,
        do: map_actions(result, &throw_action(&1, me.position)),
        else: flat_map_actions(result, &unit_throw/1)

    landings = for {:spawn, _creature, {_, _, _} = position, _opts} <- actions_of(result), do: position

    if landings == [] do
      result
    else
      Encounter.chain(result, ctx, fn _ctx -> for(position <- landings, do: {:timer, {:shards, position}, @rock_ms}) end)
    end
  end

  # The rock's unit in front of him toward the player (at most @throw_m away), and the throw his own cast at it.
  defp throw_action({:spawn, creature, {_, _, _} = at, opts}, from), do: {:spawn, creature, in_front(from, at), opts}

  defp throw_action({:cast, {:spawned, tag}, @rock_cast, {:spawned, tag}}, _from),
    do: {:cast, :self, @rock_cast, {:spawned, tag}}

  defp throw_action(action, _from), do: action

  # During Ground and Pound the rock's unit casts Magma Rock: it leaves the circles to the shards too.
  defp unit_throw({:cast, {:spawned, tag} = unit, @rock_cast, {:spawned, tag}} = cast),
    do: [{:set_flags, unit, %{scripted_proxies: @circles}}, cast]

  defp unit_throw(action), do: [action]

  @doc "Where the rock lands: from `from` toward `at`, at most `@throw_m` (8 m) away (the player's own place when nearer)."
  def in_front({fx, fy, fz}, {tx, _ty, tz} = at) do
    {dx, dz} = {tx - fx, tz - fz}
    d = :math.sqrt(dx * dx + dz * dz)
    if d <= @throw_m, do: at, else: {fx + dx / d * @throw_m, fy, fz + dz / d * @throw_m}
  end

  defp map_actions({actions, state}, fun) when is_list(actions), do: {Enum.map(actions, fun), state}
  defp map_actions(actions, fun) when is_list(actions), do: Enum.map(actions, fun)
  defp map_actions(other, _fun), do: other

  defp flat_map_actions({actions, state}, fun) when is_list(actions), do: {Enum.flat_map(actions, fun), state}
  defp flat_map_actions(actions, fun) when is_list(actions), do: Enum.flat_map(actions, fun)
  defp flat_map_actions(other, _fun), do: other

  defp destruction(ctx, result) do
    cfg = args(ctx).extra["burn_down"]
    level = (Context.owner(ctx) || %{})[:level]
    opts = [tag: "bombs", count: 1, faction: @bomb_faction] ++ if(level, do: [level: level], else: [])

    bombs =
      for p <- Context.players(ctx), p.alive? do
        {:spawn, cfg["bomb"] || @bomb, p.position, opts}
      end

    if bombs == [] do
      result
    else
      Encounter.chain(result, ctx, fn _ctx ->
        bombs ++ [{:set_flags, {:spawned, "bombs"}, %{passive: true, stationary: true, invulnerable: true}}, {:auto_attack, {:spawned, "bombs"}, false}, {:timer, :detonate, cfg["cast_ms"]}]
      end)
    end
  end

  defp actions_of({actions, _state}) when is_list(actions), do: actions
  defp actions_of(actions) when is_list(actions), do: actions
  defp actions_of(_), do: []
end
