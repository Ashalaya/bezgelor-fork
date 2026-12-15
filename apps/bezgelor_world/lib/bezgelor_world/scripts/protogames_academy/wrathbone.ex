defmodule BezgelorWorld.Scripts.ProtogamesAcademy.Wrathbone do
  @moduledoc """
  Wrathbone (objective 4346; Creature2 67944 / 71226): the encounter block in `protogames-academy.json`
  (phases, rotation, the transitions' casts and spawns) plus what data cannot say. Research:
  `docs/dungeons/protogames-academy.md`, `docs/research/2026-10-12-protogames-academy.md`.

    * **Ground and Pound** (a 30 s channel; veteran 15 s): the module opens its interrupt armor (2, veteran 5; Spell4
      81837) for the channel only; an interrupt that gets through stops it.
    * **Magma Rock**: the circle falls on a player (a hazard unit); where it landed it throws eight Magma Shards
      (68095 units that fly outward and cast circles: `Scripts.ProtogamesAcademy.Shrapnel`). Challenge 4487.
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

  @gp [76_742, 82_381]
  @rock_ms 5_400
  @shard_ms 6_500
  @bomb 68_079
  @bomb_faction 1322

  @impl true
  def on_load(ctx), do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], Map.merge(state(ctx), %{gp: false})} end)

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
    level = (Context.owner(ctx) || %{})[:level]
    opts = [tag: "shards", count: 1, faction: 682] ++ if(level, do: [level: level], else: [])

    # Each shard faces away from where the rock landed (`yaw`: it flies along (sin yaw, cos yaw), `Shrapnel`): the rock
    # is gone by now (its hazard lingers `@rock_ms`, as long as the shards wait), so a shard cannot read its way out
    # from it (#2068).
    for n <- 0..(cfg["count"] - 1) do
      a = 2 * :math.pi() * n / cfg["count"]
      {dx, dz} = {:math.cos(a), :math.sin(a)}
      {:spawn, cfg["creature"], {x + 2.0 * dx, y, z + 2.0 * dz}, [yaw: :math.atan2(dx, dz)] ++ opts}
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

  # Where each rock lands, the shards follow.
  defp rock(ctx, result) do
    landings = for {:spawn, _creature, {_, _, _} = position, _opts} <- actions_of(result), do: position

    if landings == [] do
      result
    else
      Encounter.chain(result, ctx, fn _ctx -> for(position <- landings, do: {:timer, {:shards, position}, @rock_ms}) end)
    end
  end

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
