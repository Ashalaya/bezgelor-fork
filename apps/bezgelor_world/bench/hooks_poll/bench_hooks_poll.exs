# Hooks poll, Step 0: what ScriptHooks.creatures_ticked/4 costs in a real 51-world zone, the old poll
# (a copy of the code before the quiet-creature and range-bound short cuts) against the new one.
#   cd apps/bezgelor_world && PROBE_PLAYERS=13 ../../scripts/limited.sh mix run bench/hooks_poll/bench_hooks_poll.exs
# (MIX_ENV=test, BEZGELOR_DATA_DIR as for the tests.)
alias BezgelorCore.{Entity, EntityId}
alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, ScriptHooks, Scripts}
alias BezgelorWorld.EncounterSim.Kit

defmodule HooksPollBench.Old do
  alias BezgelorCore.Entity
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.{Creatures, ScriptHooks, Scripts}

  defp scripts(state), do: ScriptHooks.scripts(state)
  defp put(state, %Scripts{} = s), do: Map.put(state, :scripts, s)
  defp fire(state, key, hook, args, effect), do: ScriptHooks.fire(state, key, hook, args, effect)

  defp fire_type(state, type, hook, args, effect),
    do: Enum.reduce(Scripts.keys(scripts(state), type), state, &fire(&2, &1, hook, args, effect))

  defp player_view(state, guid) do
    with %{} = info <- state.player_info[guid], %Entity{} = e <- state.entities[guid], do: Context.player_view(e, info)
  end

  def creatures_ticked(state, elapsed_ms, now, effect) do
    s = scripts(state)

    state =
      if map_size(s.creature_keys) == 0,
        do: state,
        else: Enum.reduce(Map.keys(s.creature_keys), state, &sync_creature(&2, &1, now, effect))

    Enum.reduce(Map.values(scripts(state).instances), state, fn
      %{update?: true, disabled: false, key: key}, state -> fire(state, key, :update, [elapsed_ms], effect)
      _, state -> state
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

world = String.to_integer(System.get_env("PROBE_WORLD", "51"))
n_players = String.to_integer(System.get_env("PROBE_PLAYERS", "13"))
reps = String.to_integer(System.get_env("REPS", "300"))
level = 15
inst = 8
zone = {world, inst}
classes = [1, 2, 3, 4, 5, 7]
sink = fn -> spawn(fn -> l = fn l -> receive do :stop -> :ok; _ -> l.(l) end end; l.(l) end) end

for app <- [:bezgelor_core, :bezgelor_data, :bezgelor_protocol, :bezgelor_db, :bezgelor_world, :bezgelor_events],
    {:ok, mods} = :application.get_key(app, :modules),
    m <- mods,
    do: Code.ensure_loaded(m)

{:ok, pid} = InstanceSupervisor.start_instance(world, inst, %{id: world, name: "hookspoll"})
Process.sleep(8_000)
base = :sys.get_state(pid, 180_000)
creatures = Map.values(base.zone_creatures.creatures)
IO.puts("world #{world}: #{length(creatures)} creatures; schedulers #{System.schedulers_online()}")

cells =
  creatures
  |> Enum.group_by(fn c ->
    {x, _y, z} = c.entity.position
    {trunc(x / 50), trunc(z / 50)}
  end)
  |> Enum.sort_by(fn {cell, cs} -> {-length(cs), cell} end)
  |> Enum.reduce([], fn {_cell, cs}, acc ->
    p = cs |> Enum.min_by(& &1.entity.guid) |> then(& &1.entity.position)
    {x, _, z} = p

    if length(acc) < n_players and Enum.all?(acc, fn {ax, _, az} -> :math.sqrt((ax - x) ** 2 + (az - z) ** 2) >= 150 end),
      do: [p | acc],
      else: acc
  end)
  |> Enum.reverse()

city = div(n_players, 3)
spots = List.duplicate(hd(cells), city) ++ Enum.take(Stream.cycle(tl(cells) ++ [hd(cells)]), n_players - city)

for {pos, i} <- Enum.with_index(spots) do
  id = 9_600_000 + i
  guid = EntityId.player(id)
  class = Enum.at(classes, rem(i, length(classes)))
  entity = %Entity{guid: guid, type: :player, name: "Hp#{i}", level: level, position: pos, rotation: {0.0, 0.0, 0.0}, health: 1, max_health: 1}

  character = %{
    id: id, name: "Hp#{i}", race: 1, sex: 0, flags: 0, class: class, level: level, faction_id: 167, login: false,
    equipped: Kit.gear(class, level, :quest)
  }

  :ok = Instance.enter(zone, entity, character, sink.())
end

Process.sleep(6_000)
st = :sys.get_state(pid, 180_000)
:ok = :sys.suspend(pid)

s = ScriptHooks.scripts(st)
keys = s.creature_keys
n_range = Enum.count(keys, fn {_g, ks} -> Enum.any?(ks, fn k -> is_number(Scripts.get(s, k).range) end) end)
n_creature_inst = Enum.count(s.instances, fn {k, _} -> elem(k, 0) == :creature end)
n_upd = Enum.count(s.instances, fn {_k, i} -> i.update? and not i.disabled end)

by_mod =
  s.instances
  |> Enum.filter(fn {k, _} -> elem(k, 0) == :creature end)
  |> Enum.frequencies_by(fn {k, _} -> elem(k, 2) end)
  |> Enum.sort_by(&(-elem(&1, 1)))
  |> Enum.take(8)

states =
  keys
  |> Map.keys()
  |> Enum.map(fn g -> st.zone_creatures.creatures[g] && st.zone_creatures.creatures[g].ai.state end)
  |> Enum.frequencies()

IO.puts("players #{map_size(st.player_info)}; creatures #{map_size(st.zone_creatures.creatures)}")

IO.puts(
  "SCRIPTED creatures (with a creature script): #{map_size(keys)}; with a range script: #{n_range}; " <>
    "script instances #{map_size(s.instances)} (creature #{n_creature_inst}; with update/2 and enabled: #{n_upd})"
)

IO.puts("scripted creatures by AI state: #{inspect(states)}")
IO.puts("top creature script modules: #{inspect(by_mod)}")

effect = fn state, _action -> state end
now = System.monotonic_time(:millisecond)

strip = fn st ->
  s = ScriptHooks.scripts(st)
  %{st | scripts: %{s | log: Enum.map(s.log, &Map.delete(&1, :at))}}
end

# Prime both (the first tick writes each creature's record), check the zone is left identical, then time steady state.
old1 = HooksPollBench.Old.creatures_ticked(st, 125, now, effect)
new1 = ScriptHooks.creatures_ticked(st, 125, now, effect)
IO.puts("first tick equal (zone state): #{strip.(old1) == strip.(new1)}")
old2 = HooksPollBench.Old.creatures_ticked(old1, 125, now + 125, effect)
new2 = ScriptHooks.creatures_ticked(new1, 125, now + 125, effect)
IO.puts("second tick equal (zone state): #{strip.(old2) == strip.(new2)}")

pct = fn xs, p -> xs |> Enum.sort() |> Enum.at(min(trunc(length(xs) * p), length(xs) - 1)) end

bench = fn label, f ->
  _ = f.()
  ts = for _ <- 1..reps, do: elem(:timer.tc(f), 0)

  IO.puts(
    "  #{String.pad_trailing(label, 36)} p50 #{Float.round(pct.(ts, 0.5) / 1000, 3)} ms   " <>
      "p95 #{Float.round(pct.(ts, 0.95) / 1000, 3)} ms   min #{Float.round(Enum.min(ts) / 1000, 3)} ms"
  )
end

IO.puts("\n== creatures_ticked, steady state (#{n_players} players, #{reps} reps, bench process) ==")

# (the machine is shared: take the least and the median of many runs, old and new interleaved, and the new
# poll once more with the range scripts' ranges removed, to see what the quiet part alone costs)
no_ranges = %{new2 | scripts: Enum.reduce(Map.keys(new2.scripts.instances), new2.scripts, fn k, s -> Scripts.update(s, k, &%{&1 | range: nil}) end)}

for round <- 1..3 do
  IO.puts(" round #{round}")
  bench.("old poll", fn -> HooksPollBench.Old.creatures_ticked(old2, 125, now + 250, effect) end)
  bench.("new poll", fn -> ScriptHooks.creatures_ticked(new2, 125, now + 250, effect) end)
  bench.("new poll, no range scripts", fn -> ScriptHooks.creatures_ticked(no_ranges, 125, now + 250, effect) end)
  bench.("old poll, no range scripts", fn -> HooksPollBench.Old.creatures_ticked(no_ranges, 125, now + 250, effect) end)
end

# The same with 2% of the scripted creatures changing AI state every tick (they take the full path in both).
guids = Map.keys(keys)
busy = Enum.take_every(guids, 50)

flip = fn st, tag ->
  Enum.reduce(busy, st, fn g, st ->
    update_in(st.zone_creatures.creatures[g].ai, fn ai -> %{ai | state: if(tag == :a, do: :wandering, else: :idle)} end)
  end)
end

IO.puts("\n== with #{length(busy)} scripted creatures changing state every tick (2%) ==")
oa = HooksPollBench.Old.creatures_ticked(flip.(old2, :a), 125, now + 300, effect)
na = ScriptHooks.creatures_ticked(flip.(new2, :a), 125, now + 300, effect)
bench.("old poll", fn -> HooksPollBench.Old.creatures_ticked(flip.(oa, :b), 125, now + 350, effect) end)
bench.("new poll", fn -> ScriptHooks.creatures_ticked(flip.(na, :b), 125, now + 350, effect) end)
bench.("(the state flipping alone)", fn -> flip.(oa, :b) end)

:sys.resume(pid)
System.halt(0)
