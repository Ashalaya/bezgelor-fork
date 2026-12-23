defmodule BezgelorWorld.Scripts.Skullcano.Octog do
  @moduledoc """
  Bosun Octog (objective 323; Creature2 24486 / 24894): the encounter block in
  `skullcano.json` plus Shred, Razooki's pod, the Ink Shield and Broken Armor.
  Research: `docs/dungeons/skullcano.md`, `docs/research/2026-10-12-skullcano.md`.

    * **Hookshot, then Shred** (reference): the player Hookshot (31283) pulls is Shred's
      target (41850). Octog has no interrupt armor (-1) except while he casts
      Shred (1: guess); an interrupt that gets through cancels it and gives the
      Moment of Opportunity `83306` (5 s Vulnerability). Shred is a Multiphase
      cast of 2.5 s (three phases, 0.5 / 1 / 1 s); its channel columns (1 / 3 /
      1 s, "2.5 s cast + 3 s channel" in the guides) are not read by the client
      (`BezgelorWorld.Spell.CastMethod`, #293), so the window closes with the
      last phase (`on_cast_completed`).
    * **Radio Dispatch**: the pod's circle falls on a player (a hazard unit; Spell4
      41455); 4 s later Razooki (39419 / 56779) lands there and fights (his kit is data).
    * **Ink Shield** (below 70%, every 95 s): Octog is untouchable (designed: the
      table's 41503 "damage reduction" is an aura a script cannot take off a creature)
      until the Squirgs the shield brings (3, veteran 4) are dead or 45 s have passed. Each
      Squirg grows for 10 s and then explodes (10 m); breaking the shield early gives the
      Moment of Opportunity (guess, a reward for the Squirg work).
    * **Broken Armor** (63273, +5% damage taken per stack): a Monkey Mine that
      explodes on Octog (`Skullcano.MonkeyMine`) stacks it; challenge 943 "Bury the
      Bosun" wants ten when he dies (`octog_down` carries the count).

  Signals: `boss_engaged` / `boss_reset` / `boss_down`, `octog_down` (stacks) to the map.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}

  @shred 41_850
  @shred_delay_ms 2_200
  # Safety net only: the cast completes or is interrupted by 2.5 s; this closes the window of a
  # Shred whose cast never started (he was busy or crowd controlled).
  @shred_forget_ms 4_500
  @shred_armor 1
  @razooki %{"normal" => 39_419, "veteran" => 56_779}
  @pod_ms 4_000
  @hazard 56_572
  @shield_ms 45_000
  @broken_armor 63_273
  @long_moo 83_306
  @goal 10

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{stacks: 0, shred: false, shield: false, squirgs: 0})}
    end)
  end

  @impl true
  def on_timer({:ability, index} = name, data, ctx) do
    ability = Enum.at(args(ctx).abilities, index)
    result = super(name, data, ctx)
    actions = actions_of(result)

    case ability && ability.name do
      "Hookshot" ->
        case Enum.find(actions, &match?({:cast, :self, 31_283, guid} when is_integer(guid), &1)) do
          {:cast, :self, _, guid} -> Encounter.chain(result, ctx, fn _ -> [{:timer, {:shred, guid}, @shred_delay_ms}] end)
          _ -> result
        end

      "Radio Dispatch" ->
        case Enum.find(actions, &match?({:spawn, @hazard, {_, _, _}, _}, &1)) do
          {:spawn, _, position, _} -> Encounter.chain(result, ctx, fn _ -> [{:timer, {:razooki, position}, @pod_ms}] end)
          _ -> result
        end

      "Ink Shield" ->
        # (the squirgs come with the shield, from the ability's actions)
        count = squirg_count(ability)
        Encounter.chain(result, ctx, fn ctx -> shield_up(ctx, count) end)

      _ ->
        result
    end
  end

  def on_timer({:shred, guid}, _data, ctx) do
    case Context.player(ctx, guid) do
      %{alive?: true} ->
        {[{:set_interrupt_armor, :self, @shred_armor}, {:cast, :self, @shred, guid}, {:timer, :shred_end, @shred_forget_ms}], %{state(ctx) | shred: true}}

      _ ->
        :ok
    end
  end

  def on_timer(:shred_end, _data, ctx) do
    if state(ctx).shred, do: {[{:set_interrupt_armor, :self, -1}], %{state(ctx) | shred: false}}, else: :ok
  end

  def on_timer({:razooki, position}, _data, ctx) do
    id = @razooki[Encounter.difficulty(ctx)] || @razooki["normal"]
    [{:spawn, id, position, %{tag: :razooki, aggro: true, faction: 390}}]
  end

  def on_timer(:shield_end, _data, ctx) do
    if state(ctx).shield, do: shield_down(ctx, :timed_out), else: :ok
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # The last phase ran: the window closes with the cast.
  @impl true
  def on_cast_completed(@shred, _hit, ctx) do
    if state(ctx).shred,
      do: {[{:cancel_timer, :shred_end}, {:set_interrupt_armor, :self, -1}], %{state(ctx) | shred: false}},
      else: :ok
  end

  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    if state(ctx).shred and @shred in spell4_ids do
      Logger.info("[Script] Octog's Shred interrupted", zone_id: ctx.world_id)
      mechanic("shred", "interrupted")
      {[{:cancel_timer, :shred_end}, {:set_interrupt_armor, :self, -1}], %{state(ctx) | shred: false}}
    else
      :ok
    end
  end

  # A Squirg died (its script): when they are all gone the shield breaks.
  @impl true
  def on_signal(:squirg_down, _data, ctx) do
    s = state(ctx)

    cond do
      not s.shield -> :ok
      s.squirgs <= 1 -> shield_down(%{ctx | state: %{s | squirgs: 0}}, :broken)
      true -> {[], %{s | squirgs: s.squirgs - 1}}
    end
  end

  # A Monkey Mine went off on him.
  def on_signal(:broken_armor, _data, ctx) do
    n = state(ctx).stacks + 1
    Logger.info("[Script] Octog: Broken Armor x#{n}", zone_id: ctx.world_id)
    mechanic("broken_armor", "#{n}")
    {[{:apply_aura, :self, @broken_armor}], %{state(ctx) | stacks: n}}
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  defp shield_up(ctx, count) do
    Logger.info("[Script] Octog raises his Ink Shield (#{count} Squirgs)", zone_id: ctx.world_id)
    mechanic("ink_shield", "up")

    {[{:set_flags, :self, %{invulnerable: true}}, {:timer, :shield_end, @shield_ms}], %{state(ctx) | shield: true, squirgs: count}}
  end

  defp shield_down(ctx, how) do
    Logger.info("[Script] Octog's Ink Shield is down (#{how})", zone_id: ctx.world_id)
    mechanic("ink_shield", to_string(how))
    moo = if how == :broken, do: [{:cast, :self, @long_moo, :self}], else: []
    {[{:cancel_timer, :shield_end}, {:set_flags, :self, %{invulnerable: false}}] ++ moo, %{state(ctx) | shield: false, squirgs: 0}}
  end

  defp squirg_count(%{actions: actions}) do
    Enum.find_value(actions, 0, fn
      {:spawn, _id, _where, opts} -> opts |> Map.new() |> Map.get(:count, 1)
      _ -> nil
    end)
  end

  defp squirg_count(_), do: 0

  @impl true
  def on_evade(ctx), do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], reset(state(ctx))} end)

  @impl true
  def on_death(killer, ctx) do
    stacks = state(ctx).stacks
    Logger.info("[Script] Octog down with #{stacks} Broken Armor (challenge 943 wants #{@goal})", zone_id: ctx.world_id)

    Encounter.chain(super(killer, ctx), ctx, fn ctx ->
      {[{:signal, :map, "octog_down", %{"stacks" => stacks, "goal" => @goal}}], reset(state(ctx))}
    end)
  end

  defp reset(s), do: %{s | stacks: 0, shred: false, shield: false, squirgs: 0}

  defp actions_of({actions, _state}) when is_list(actions), do: actions
  defp actions_of(actions) when is_list(actions), do: actions
  defp actions_of(_), do: []

  defp mechanic(mechanic, outcome),
    do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Bosun Octog", mechanic: mechanic, outcome: outcome})
end

defmodule BezgelorWorld.Scripts.Skullcano.Squirg do
  @moduledoc "Squirgling Offspring (38426 / 56952), Octog's Ink Shield adds: their deaths count towards breaking the shield (`Skullcano.Octog`)."
  use BezgelorWorld.Script, creature: [38_426, 56_952]

  @octog [24_486, 24_894]

  @impl true
  def on_death(_killer, _ctx), do: for(id <- @octog, do: {:signal, {:creature_id, id}, :squirg_down, nil})
end

defmodule BezgelorWorld.Scripts.Skullcano.MonkeyMine do
  @moduledoc """
  Octog's Monkey Mines (Creature2 33556): they lie where they land. A mine that Octog
  stands in (3.5 m, the Proximity Explosion's circle 63272) goes off on him and stacks
  Broken Armor (`Skullcano.Octog`); one a player steps on goes off on the player.
  """
  use BezgelorWorld.Script, creature: 33_556

  alias BezgelorWorld.Script.Context

  @octog [24_486, 24_894]
  @explosion 63_272
  @reach 3.5
  @poll_ms 400
  @gone_ms 700

  @impl true
  def on_load(_ctx) do
    {[{:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}}, {:auto_attack, :self, false}, {:timer, :poll, @poll_ms}], %{}}
  end

  @impl true
  def on_timer(:poll, _data, ctx) do
    with %{position: position, alive?: true} <- owner(ctx) do
      boss = Enum.find_value(@octog, fn id -> Enum.find(Context.creatures(ctx, id), & &1.alive?) end)

      cond do
        boss && Context.distance(boss.position, position) <= @reach ->
          [{:cast, :self, @explosion, :self}, {:signal, {:creature, boss.guid}, :broken_armor, nil}, {:timer, :gone, @gone_ms}]

        Context.players_in_range(ctx, position, @reach) != [] ->
          [{:cast, :self, @explosion, :self}, {:timer, :gone, @gone_ms}]

        true ->
          [{:timer, :poll, @poll_ms}]
      end
    end
  end

  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok
end
