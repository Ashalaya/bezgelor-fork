defmodule BezgelorWorld.Zone.ScriptHooksPollTest.RecA do
  @moduledoc false
  use BezgelorWorld.Script, creature: [1]

  def on_enter_combat(target, ctx) do
    note(ctx, :on_enter_combat, [target])

    if is_integer(target) and args(ctx).dmg > 0,
      do: [{:hurt, target, args(ctx).dmg, nil}],
      else: :ok
  end

  def on_threat_add(guid, ctx), do: note(ctx, :on_threat_add, [guid])
  def on_threat_remove(guid, ctx), do: note(ctx, :on_threat_remove, [guid])
  def on_evade(ctx), do: note(ctx, :on_evade, [])
  def on_reset(ctx), do: note(ctx, :on_reset, [])
  def on_damaged(attacker, amount, ctx), do: note(ctx, :on_damaged, [attacker, amount])

  defp note(ctx, hook, args) do
    Process.put(:hook_log, [{ctx.key, hook, args} | Process.get(:hook_log, [])])
    :ok
  end
end

defmodule BezgelorWorld.Zone.ScriptHooksPollTest.RecB do
  @moduledoc false
  # A ranged creature script with an `update`: entering its range pushes the player (an effect on a player
  # that the following creatures' range checks must see).
  use BezgelorWorld.Script, creature: [2], range: 25.0

  def on_enter_combat(target, ctx), do: note(ctx, :on_enter_combat, [target])
  def on_threat_add(guid, ctx), do: note(ctx, :on_threat_add, [guid])
  def on_threat_remove(guid, ctx), do: note(ctx, :on_threat_remove, [guid])
  def on_evade(ctx), do: note(ctx, :on_evade, [])
  def on_reset(ctx), do: note(ctx, :on_reset, [])

  def on_enter_range(player, ctx) do
    note(ctx, :on_enter_range, [player])
    if args(ctx).push > 0, do: [{:advance_objective, player.guid, 1, args(ctx).push}], else: :ok
  end

  def on_exit_range(player, ctx), do: note(ctx, :on_exit_range, [player])
  def update(elapsed, ctx), do: note(ctx, :update, [elapsed])

  defp note(ctx, hook, args) do
    Process.put(:hook_log, [{ctx.key, hook, args} | Process.get(:hook_log, [])])
    :ok
  end
end

defmodule BezgelorWorld.Zone.ScriptHooksPollTest.RecC do
  @moduledoc false
  use BezgelorWorld.Script, creature: [3], range: 6.0

  def on_evade(ctx), do: note(ctx, :on_evade, [])
  def on_enter_range(player, ctx), do: note(ctx, :on_enter_range, [player])
  def on_exit_range(player, ctx), do: note(ctx, :on_exit_range, [player])

  defp note(ctx, hook, args) do
    Process.put(:hook_log, [{ctx.key, hook, args} | Process.get(:hook_log, [])])
    :ok
  end
end

defmodule BezgelorWorld.Zone.ScriptHooksPollTest.MapRec do
  @moduledoc false
  # An instance script with `update` that hears of every creature evade.
  use BezgelorWorld.Script, map: [1]

  def on_unit_evade(view, ctx), do: note(ctx, :on_unit_evade, [view])
  def update(elapsed, ctx), do: note(ctx, :update, [elapsed])

  defp note(ctx, hook, args) do
    Process.put(:hook_log, [{ctx.key, hook, args} | Process.get(:hook_log, [])])
    :ok
  end
end

defmodule BezgelorWorld.Zone.ScriptHooksPollTest.MapQuiet do
  @moduledoc false
  use BezgelorWorld.Script, map: [1]

  def on_unit_evade(view, ctx) do
    Process.put(:hook_log, [{ctx.key, :on_unit_evade, [view]} | Process.get(:hook_log, [])])
    :ok
  end
end

defmodule BezgelorWorld.Zone.ScriptHooksPollTest.MapDisabled do
  @moduledoc false
  use BezgelorWorld.Script, map: [1]

  def update(elapsed, ctx) do
    Process.put(:hook_log, [{ctx.key, :update, [elapsed]} | Process.get(:hook_log, [])])
    :ok
  end
end

defmodule BezgelorWorld.Zone.ScriptHooksPollTest.Reference do
  @moduledoc false
  # The polling as it was before the quiet-creature and range-bound short cuts (Step 0 of the hooks poll):
  # `ScriptHooks.creatures_ticked/4`, `sync_creature/4` and `range_check/5` copied unchanged.
  alias BezgelorCore.Entity
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.{Creatures, ScriptHooks, Scripts}

  defp scripts(state), do: ScriptHooks.scripts(state)
  defp put(state, %Scripts{} = s), do: Map.put(state, :scripts, s)
  defp fire(state, key, hook, args, effect), do: ScriptHooks.fire(state, key, hook, args, effect)

  defp fire_type(state, type, hook, args, effect) do
    Enum.reduce(Scripts.keys(scripts(state), type), state, &fire(&2, &1, hook, args, effect))
  end

  defp player_view(state, guid) do
    with %{} = info <- state.player_info[guid],
         %Entity{} = e <- state.entities[guid],
         do: Context.player_view(e, info)
  end

  def creatures_ticked(state, elapsed_ms, now, effect) do
    s = scripts(state)

    state =
      if map_size(s.creature_keys) == 0,
        do: state,
        else: Enum.reduce(Map.keys(s.creature_keys), state, &sync_creature(&2, &1, now, effect))

    Enum.reduce(Map.values(scripts(state).instances), state, fn
      %{update?: true, disabled: false, key: key}, state ->
        fire(state, key, :update, [elapsed_ms], effect)

      _, state ->
        state
    end)
  end

  defp sync_creature(state, guid, now, effect) do
    s = scripts(state)
    keys = Scripts.creature_keys(s, guid)
    creature = state.zone_creatures.creatures[guid]

    case {keys, creature} do
      {[], _} ->
        state

      {_, nil} ->
        state

      {keys, %{ai: ai} = creature} ->
        threat = MapSet.new(Map.keys(ai.threat_table || %{}))
        {old_state, old_threat} = Map.get(s.seen, guid, {:idle, MapSet.new()})
        state = put(state, %{s | seen: Map.put(s.seen, guid, {ai.state, threat})})

        hooks =
          cond do
            old_state not in [:combat, :dead] and ai.state == :combat ->
              target = ai.target_guid || threat |> MapSet.to_list() |> List.first()
              [{:on_enter_combat, [target]}]

            old_state == :combat and ai.state == :evade ->
              [{:on_evade, []}]

            old_state == :combat and ai.state not in [:combat, :evade, :dead] ->
              [{:on_evade, []}, {:on_reset, []}]

            old_state == :evade and ai.state not in [:evade, :combat, :dead] ->
              [{:on_reset, []}]

            true ->
              []
          end

        threat_hooks =
          if ai.state == :combat and old_state == :combat do
            for(g <- MapSet.difference(threat, old_threat), do: {:on_threat_add, [g]}) ++
              for g <- MapSet.difference(old_threat, threat), do: {:on_threat_remove, [g]}
          else
            []
          end

        state =
          Enum.reduce(hooks ++ threat_hooks, state, fn {hook, args}, state ->
            Enum.reduce(keys, state, &fire(&2, &1, hook, args, effect))
          end)

        state =
          if Enum.any?(hooks, &match?({:on_evade, _}, &1)),
            do: fire_type(state, :map, :on_unit_evade, [Context.creature_view(creature)], effect),
            else: state

        range_check(state, guid, keys, now, effect)
    end
  end

  defp range_check(state, guid, keys, now, effect) do
    Enum.reduce(keys, state, fn key, state ->
      case Scripts.get(scripts(state), key) do
        %{range: range, in_range: was} when is_number(range) ->
          with %{entity: _} = c <- Creatures.get(state.zone_creatures, guid, now) do
            position = c.entity.position

            now_in =
              for {pg, %{}} <- state.player_info,
                  %Entity{position: pp, health: h} <- [state.entities[pg]],
                  (h || 0) > 0,
                  Context.distance(pp, position) <= range,
                  into: MapSet.new(),
                  do: pg

            state = put(state, Scripts.update(scripts(state), key, &%{&1 | in_range: now_in}))

            state =
              Enum.reduce(MapSet.difference(now_in, was), state, fn pg, state ->
                fire(state, key, :on_enter_range, [player_view(state, pg)], effect)
              end)

            Enum.reduce(MapSet.difference(was, now_in), state, fn pg, state ->
              case player_view(state, pg) do
                nil -> state
                p -> fire(state, key, :on_exit_range, [p], effect)
              end
            end)
          else
            _ -> state
          end

        _ ->
          state
      end
    end)
  end
end

defmodule BezgelorWorld.Zone.ScriptHooksPollTest do
  @moduledoc """
  `ScriptHooks.creatures_ticked/4` against the polling it replaced (`Reference`, a verbatim copy), side by side on
  a simulated zone: the same random schedule of creature state changes (idle, combat, threat changes, evade, reset,
  death, respawn, several changes within one tick), of player movement (including placements at, just inside and just
  outside a script's range) and of effects the hooks themselves cause (a hook damaging or pushing a player while
  the later creatures are still being looked at), over many ticks. The hook calls (with their arguments, in order) and
  the zone state after every tick must be identical. A cost test asserts the point of the change: a zone of
  idle scripted creatures costs a fraction of the old poll. Mutants of the new source (a skipped transition, a range
  skip with a bound that is too tight, hooks in another order, a quiet test that ignores the threat, a range skip
  with players already in range) must each be caught by the same comparison.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Zone.{Creatures, ScriptHooks, Scripts}

  alias BezgelorWorld.Zone.ScriptHooksPollTest.{
    MapDisabled,
    MapQuiet,
    MapRec,
    RecA,
    RecB,
    RecC,
    Reference
  }

  @t0 1_000_000
  @ticks 400
  @seeds [1, 2, 3, 4, 5, 6]
  @n_creatures 70
  @players Enum.to_list(1..9)

  # -- the simulated zone --------------------------------------------------------------

  defp rnd(n), do: :rand.uniform(n)
  defp chance(p), do: :rand.uniform() < p
  defp pick(list), do: Enum.at(list, rnd(length(list)) - 1)
  defp coord, do: :rand.uniform() * 120.0

  defp new_creature(guid) do
    pos = {coord(), :rand.uniform() * 4.0, coord()}

    %{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: 1000 + guid,
        name: "C#{guid}",
        position: pos,
        health: 100,
        max_health: 100,
        level: 5
      },
      ai: %AI{state: :idle, spawn_position: pos, wander_enabled: false},
      spawn_position: pos
    }
  end

  defp creature_guid(i), do: 1000 + i

  defp initial_state do
    creatures =
      Map.new(1..@n_creatures, fn i -> {creature_guid(i), new_creature(creature_guid(i))} end)

    # Ordinary (idle for good) creatures dominate a real zone: 1..40 plain scripts, then the ranged ones.
    layout =
      for i <- 1..@n_creatures do
        cond do
          i <= 30 -> [{RecA, %{dmg: if(rem(i, 3) == 0, do: 40, else: 0)}}]
          i <= 40 -> [{RecB, %{push: if(rem(i, 2) == 0, do: 7, else: 0)}}]
          i <= 48 -> [{RecC, nil}]
          i <= 52 -> [{RecA, %{dmg: 5}}, {RecB, %{push: 3}}]
          i <= 55 -> [{RecA, %{dmg: 0}}, {RecC, nil}]
          i <= 60 -> [{RecC, nil}, {RecB, %{push: 0}}]
          true -> []
        end
      end

    s =
      Enum.reduce(Enum.zip(1..@n_creatures, layout), Scripts.new(), fn {i, mods}, s ->
        Enum.reduce(mods, s, fn {mod, args}, s ->
          g = creature_guid(i)
          Scripts.add(s, {:creature, g, mod}, :creature, mod, args, g)
        end)
      end)

    s = Scripts.add(s, {:map, MapRec, nil}, :map, MapRec, nil, nil)
    s = Scripts.add(s, {:map, MapQuiet, nil}, :map, MapQuiet, nil, nil)
    s = Scripts.add(s, {:map, MapDisabled, nil}, :map, MapDisabled, nil, nil)
    s = Scripts.update(s, {:map, MapDisabled, nil}, &%{&1 | disabled: true})

    entities =
      for g <- @players, into: %{} do
        {g,
         %Entity{
           guid: g,
           type: :player,
           name: "P#{g}",
           position: {coord(), 1.0, coord()},
           health: 300,
           max_health: 300,
           level: 5
         }}
      end

    player_info =
      for g <- @players,
          into: %{},
          do: {g, %{character: %{id: g, name: "P#{g}", race: 1, class: 1, faction_id: 167}}}

    # one in player_info without an entity, one entity without player_info
    player_info = Map.put(player_info, 10, %{character: %{id: 10, name: "Ghost"}})

    entities =
      Map.put(entities, 11, %Entity{
        guid: 11,
        type: :player,
        name: "Orphan",
        position: {1.0, 1.0, 1.0},
        health: 10
      })

    %{
      zone_id: 1,
      instance_id: 1,
      zone_creatures: %Creatures{world_id: 1, creatures: creatures},
      player_info: player_info,
      entities: entities,
      scripts: s
    }
  end

  # What a hook's action does in the zone: damage and push.
  defp effect(state, {:damage, guid, amount, _src}) do
    cond do
      Map.has_key?(state.entities, guid) ->
        update_in(state.entities[guid], fn e ->
          %{e | health: max((e.health || 0) - amount, 0)}
        end)

      true ->
        state
    end
  end

  defp effect(state, {:quest_advance, guid, _objective, amount}) do
    case state.entities[guid] do
      %Entity{position: {x, y, z}} = e ->
        x = x + amount
        x = if x > 130.0, do: x - 130.0, else: x
        put_in(state.entities[guid], %{e | position: {x, y, z}})

      _ ->
        state
    end
  end

  defp effect(state, _other), do: state

  # -- the random schedule -------------------------------------------------------------

  defp ai_op(ai, op) do
    players = @players

    case op do
      :engage ->
        t = pick(players)

        %{
          ai
          | state: :combat,
            target_guid: t,
            threat_table: Map.put(ai.threat_table || %{}, t, 10.0)
        }

      :threat_add ->
        %{
          ai
          | threat_table:
              Map.put(ai.threat_table || %{}, pick(players ++ [creature_guid(1)]), 5.0)
        }

      :threat_drop ->
        case Map.keys(ai.threat_table || %{}) do
          [] -> ai
          ks -> %{ai | threat_table: Map.delete(ai.threat_table, pick(ks))}
        end

      :threat_reweight ->
        %{ai | threat_table: Map.new(ai.threat_table || %{}, fn {g, v} -> {g, v + 1.0} end)}

      :retarget ->
        %{ai | target_guid: pick(players)}

      :evade ->
        %{ai | state: :evade, threat_table: %{}, target_guid: nil}

      :home ->
        %{ai | state: :idle, threat_table: %{}, target_guid: nil}

      :die ->
        %{ai | state: :dead, threat_table: %{}, target_guid: nil}

      :nil_threat ->
        %{ai | threat_table: nil}

      :wander ->
        %{ai | state: :wandering}
    end
  end

  @ops [
    :engage,
    :engage,
    :threat_add,
    :threat_add,
    :threat_drop,
    :threat_reweight,
    :retarget,
    :evade,
    :home,
    :home,
    :die,
    :nil_threat,
    :wander
  ]

  defp mutate(state, tick) do
    state
    |> mutate_creatures()
    |> mutate_players()
    |> mutate_zone(tick)
  end

  defp mutate_creatures(state) do
    Enum.reduce(1..@n_creatures, state, fn i, state ->
      g = creature_guid(i)

      cond do
        not Map.has_key?(state.zone_creatures.creatures, g) ->
          if chance(0.2),
            do: put_in(state.zone_creatures.creatures[g], new_creature(g)),
            else: state

        chance(0.06) ->
          ops = for _ <- 1..rnd(3), do: pick(@ops)

          update_in(state.zone_creatures.creatures[g], fn c ->
            %{c | ai: Enum.reduce(ops, c.ai, &ai_op(&2, &1))}
          end)

        chance(0.01) ->
          # a moving creature (its position is interpolated by `now`)
          update_in(state.zone_creatures.creatures[g], fn c ->
            {x, y, z} = c.entity.position

            Map.put(c, :move, %{
              from: {x, y, z},
              to: {x + 30.0, y, z + 30.0},
              started_at: @t0,
              arrives_at: @t0 + 20_000
            })
          end)

        chance(0.005) ->
          %{
            state
            | zone_creatures: %{
                state.zone_creatures
                | creatures: Map.delete(state.zone_creatures.creatures, g)
              }
          }

        true ->
          state
      end
    end)
  end

  # Where a player is put to test a range's edge: at the range, a little inside and a little outside,
  # along an axis or on a diagonal.
  defp edge_spot(state) do
    ranged = for {g, %{entity: _}} <- state.zone_creatures.creatures, (g - 1000) in 31..60, do: g
    g = pick(ranged)
    c = state.zone_creatures.creatures[g]
    {x, y, z} = c.entity.position
    range = pick([25.0, 6.0])

    delta =
      pick([
        0.0,
        0.0,
        1.0e-12,
        -1.0e-12,
        1.0e-9,
        -1.0e-9,
        1.0e-6,
        -1.0e-6,
        0.3,
        -0.3,
        0.45,
        -0.45,
        0.6,
        -0.6,
        2.0,
        -2.0
      ])

    d = range + delta

    case rnd(4) do
      1 -> {x + d, y, z}
      2 -> {x, y + d, z}
      3 -> {x, y, z - d}
      4 -> {x + d / :math.sqrt(2), y, z + d / :math.sqrt(2)}
    end
  end

  defp mutate_players(state) do
    Enum.reduce(@players, state, fn g, state ->
      e = state.entities[g]

      cond do
        e == nil ->
          state

        chance(0.12) ->
          put_in(state.entities[g], %{e | position: edge_spot(state)})

        chance(0.25) ->
          {x, y, z} = e.position

          put_in(state.entities[g], %{
            e
            | position:
                {x + (:rand.uniform() - 0.5) * 12.0, y, z + (:rand.uniform() - 0.5) * 12.0}
          })

        chance(0.03) ->
          put_in(state.entities[g], %{e | health: if(e.health > 0, do: 0, else: 300)})

        chance(0.01) ->
          put_in(state.entities[g], %{e | health: nil})

        chance(0.01) ->
          %{state | entities: Map.delete(state.entities, g)}

        chance(0.01) ->
          %{state | player_info: Map.delete(state.player_info, g)}

        true ->
          state
      end
      |> restore(g)
    end)
  end

  # (a removed player comes back a few ticks later)
  defp restore(state, g) do
    state =
      if Map.has_key?(state.entities, g) or not chance(0.3),
        do: state,
        else:
          put_in(state.entities[g], %Entity{
            guid: g,
            type: :player,
            name: "P#{g}",
            position: {coord(), 1.0, coord()},
            health: 300
          })

    if Map.has_key?(state.player_info, g) or not chance(0.3),
      do: state,
      else: put_in(state.player_info[g], %{character: %{id: g, name: "P#{g}"}})
  end

  defp mutate_zone(state, _tick) do
    s = state.scripts
    i = rnd(@n_creatures)
    g = creature_guid(i)

    s =
      cond do
        chance(0.01) ->
          # an unload (its record of the creature goes with it) ...
          case Scripts.creature_keys(s, g) do
            [key | _] -> %{Scripts.remove(s, key) | seen: Map.delete(s.seen, g)}
            [] -> s
          end

        chance(0.01) ->
          # ... a late load
          mod = pick([RecA, RecB, RecC])
          Scripts.add(s, {:creature, g, mod}, :creature, mod, %{dmg: 3, push: 2}, g)

        chance(0.01) ->
          # a death the way `creature_died` records it
          %{s | seen: Map.put(s.seen, g, {:dead, MapSet.new()})}

        chance(0.005) ->
          # an instance whose update hook breaks the zone's quiet: a map script switched off and on
          key = {:map, MapRec, nil}
          Scripts.update(s, key, &%{&1 | disabled: not &1.disabled})

        true ->
          s
      end

    %{state | scripts: s}
  end

  # -- running a side ---------------------------------------------------------------------

  defp normalize(state) do
    s = state.scripts
    assert s.errors == []
    %{state | scripts: %{s | log: Enum.map(s.log, &Map.delete(&1, :at))}}
  end

  defp simulate(impl, seed, ticks \\ @ticks) do
    :rand.seed(:exsss, {seed, seed * 7 + 1, 13})
    Process.put(:hook_log, [])

    {state, snaps} =
      Enum.reduce(1..ticks, {initial_state(), []}, fn tick, {state, snaps} ->
        state = mutate(state, tick)
        state = impl.(state, 125, @t0 + tick * 125, &effect/2)

        {state,
         [{tick, length(Process.get(:hook_log)), :erlang.phash2(normalize(state))} | snaps]}
      end)

    log = Enum.reverse(Process.get(:hook_log))
    Process.delete(:hook_log)
    %{log: log, state: normalize(state), snaps: Enum.reverse(snaps)}
  end

  defp compare(candidate, seed, ticks \\ @ticks) do
    ref = simulate(&Reference.creatures_ticked/4, seed, ticks)
    new = simulate(candidate, seed, ticks)
    {ref, new}
  end

  defp first_difference(%{snaps: a, log: la}, %{snaps: b, log: lb}) do
    Enum.zip(a, b) |> Enum.find(fn {x, y} -> x != y end) ||
      if(la != lb, do: :log, else: nil)
  end

  defp assert_equal_run(candidate, seed, ticks \\ @ticks) do
    {ref, new} = compare(candidate, seed, ticks)

    assert first_difference(ref, new) == nil,
           "seed #{seed}: runs diverge at #{inspect(first_difference(ref, new))}"

    assert new.log == ref.log
    assert new.state == ref.state
    ref
  end

  # -- the tests -----------------------------------------------------------------------------

  test "the simulation exercises every transition, range crossings, and the hooks' own effects" do
    logs = for seed <- @seeds, do: simulate(&Reference.creatures_ticked/4, seed).log

    hooks =
      logs |> List.flatten() |> Enum.map(fn {_key, hook, _args} -> hook end) |> Enum.frequencies()

    for hook <- [
          :on_enter_combat,
          :on_threat_add,
          :on_threat_remove,
          :on_evade,
          :on_reset,
          :on_unit_evade,
          :on_enter_range,
          :on_exit_range,
          :update
        ] do
      assert Map.get(hooks, hook, 0) >= 50,
             "the simulation fires #{hook} only #{Map.get(hooks, hook, 0)} times: #{inspect(hooks)}"
    end

    # the pushes and the damage of the hooks changed the players
    assert Enum.any?(logs, fn log ->
             Enum.any?(log, fn {_k, h, [p | _]} -> h == :on_enter_combat and is_integer(p) end)
           end)
  end

  for seed <- @seeds do
    test "the new poll and the old poll fire the same hooks in the same order and leave the same zone (seed #{seed})" do
      ref = assert_equal_run(&ScriptHooks.creatures_ticked/4, unquote(seed))
      assert length(ref.log) > 500
    end
  end

  test "the new poll is much cheaper on a zone of idle scripted creatures" do
    # 600 scripted creatures, nothing in combat and no player near any range script: what a real zone is.
    n = 600

    creatures = Map.new(1..n, fn i -> {2000 + i, new_creature(2000 + i)} end)

    s =
      Enum.reduce(1..n, Scripts.new(), fn i, s ->
        mod = if rem(i, 20) == 0, do: RecC, else: RecA
        Scripts.add(s, {:creature, 2000 + i, mod}, :creature, mod, %{dmg: 0}, 2000 + i)
      end)

    state = %{
      zone_id: 1,
      instance_id: 1,
      zone_creatures: %Creatures{world_id: 1, creatures: creatures},
      player_info: %{1 => %{character: %{id: 1}}},
      entities: %{
        1 => %Entity{guid: 1, type: :player, position: {900.0, 1.0, 900.0}, health: 100}
      },
      scripts: s
    }

    run = fn impl ->
      Enum.reduce(1..20, state, fn t, st -> impl.(st, 125, @t0 + t * 125, &effect/2) end)
    end

    # (wall time, the least of several interleaved runs: reductions do not see the copying of the zone state
    # that the old poll did for every creature)
    {old_state, new_state} =
      {run.(&Reference.creatures_ticked/4), run.(&ScriptHooks.creatures_ticked/4)}

    assert normalize(new_state) == normalize(old_state)

    times =
      for _ <- 1..7 do
        {old, _} = :timer.tc(fn -> run.(&Reference.creatures_ticked/4) end)
        {new, _} = :timer.tc(fn -> run.(&ScriptHooks.creatures_ticked/4) end)
        {old, new}
      end

    {old, new} =
      {times |> Enum.map(&elem(&1, 0)) |> Enum.min(),
       times |> Enum.map(&elem(&1, 1)) |> Enum.min()}

    assert new < old * 0.7, "new poll #{new} us against #{old} us for the old: not cheaper"
  end

  describe "mutants of the new source are caught by the comparison" do
    @source Path.expand("../../../lib/bezgelor_world/zone/script_hooks.ex", __DIR__)

    # {name, source before, source after}: each text must occur exactly once in the source.
    @mutants [
      skip_a_transition: {
        "[{:on_evade, []}, {:on_reset, []}]",
        "[{:on_evade, []}]"
      },
      range_skip_bound_too_tight: {
        "bound = range * (1.0 + 1.0e-9) + 1.0e-9",
        "bound = range - 0.5"
      },
      hooks_reordered: {
        "[{:on_evade, []}, {:on_reset, []}]",
        "[{:on_reset, []}, {:on_evade, []}]"
      },
      keys_in_reverse_order: {
        "Enum.reduce(keys, state, &fire(&2, &1, hook, args, effect))",
        "Enum.reduce(Enum.reverse(keys), state, &fire(&2, &1, hook, args, effect))"
      },
      quiet_ignores_threat: {
        "map_size(table) == MapSet.size(old_threat) and\n      Enum.all?(table, fn {guid, _} -> MapSet.member?(old_threat, guid) end)",
        "true"
      },
      range_skip_with_players_in_range: {
        "if creature != nil and MapSet.size(was) == 0 and",
        "if creature != nil and"
      }
    ]

    for {name, {from, to}} <- @mutants do
      test "#{name}" do
        {from, to} = {unquote(from), unquote(to)}
        source = File.read!(@source)

        assert length(String.split(source, from)) == 2,
               "the mutation site #{inspect(from)} is not unique in the source"

        module = Module.concat(BezgelorWorld.Zone, "ScriptHooksMutant_#{unquote(name)}")

        mutated =
          source
          |> String.replace(from, to)
          |> String.replace(
            "defmodule BezgelorWorld.Zone.ScriptHooks do",
            "defmodule #{inspect(module)} do"
          )

        previous = Code.get_compiler_option(:ignore_module_conflict)
        Code.put_compiler_option(:ignore_module_conflict, true)

        try do
          Code.with_diagnostics(fn -> Code.compile_string(mutated, @source) end)
        after
          Code.put_compiler_option(:ignore_module_conflict, previous)
        end

        caught =
          Enum.any?(@seeds, fn seed ->
            {ref, new} = compare(&module.creatures_ticked/4, seed)
            first_difference(ref, new) != nil or new.log != ref.log or new.state != ref.state
          end)

        :code.purge(module)
        :code.delete(module)
        assert caught, "the mutant #{unquote(name)} was not caught by the comparison"
      end
    end
  end
end
