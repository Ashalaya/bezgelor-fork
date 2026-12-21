# Zone lag, items 1 and 2: what a moving player costs the zone process in a real 51-world zone.
#
#   cd apps/bezgelor_world && PROBE_PLAYERS=25 ../../scripts/limited.sh mix run bench/zone_lag/bench_zone_lag.exs
#
# (MIX_ENV=test, BEZGELOR_DATA_DIR and BEZGELOR_TERRAIN_DIR as for the tests; the placement of the players is
# the spike's: a third in the capital's busiest cell, the rest in the other busiest cells 150 m apart.)
#
#   1. view_diff: the walk of every creature (the answer before the index) against the index, from each
#      player's position, with `known` the creatures it has in view.
#   2. the relay of a player's movement packets (`Instance.relay_from_player/4`): the zone process's time and the
#      packets sent for 200 relays from each player, with the view range off (everyone in the zone, as before) and
#      on (200 m), once with the players where they are and once with them spread at least 600 m apart.
alias BezgelorCore.{Entity, EntityId}
alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}
alias BezgelorWorld.EncounterSim.Kit

world = String.to_integer(System.get_env("PROBE_WORLD", "51"))
n_players = String.to_integer(System.get_env("PROBE_PLAYERS", "25"))
reps = String.to_integer(System.get_env("REPS", "20"))
relays = String.to_integer(System.get_env("RELAYS", "200"))
inst = 8
zone = {world, inst}
level = 15
classes = [1, 2, 3, 4, 5, 7]

for app <- [:bezgelor_core, :bezgelor_data, :bezgelor_protocol, :bezgelor_db, :bezgelor_world, :bezgelor_events],
    {:ok, mods} = :application.get_key(app, :modules),
    m <- mods,
    do: Code.ensure_loaded(m)

counter = :counters.new(1, [])

# A connection that only counts what it is sent.
sink = fn ->
  spawn(fn ->
    loop = fn loop ->
      receive do
        {:"$gen_cast", {:send_packet, _, _}} -> :counters.add(counter, 1, 1)
        _ -> :ok
      end

      loop.(loop)
    end

    loop.(loop)
  end)
end

{:ok, pid} = InstanceSupervisor.start_instance(world, inst, %{id: world, name: "bench"})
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
  |> Enum.map(fn {_cell, cs} -> cs |> Enum.min_by(& &1.entity.guid) |> then(& &1.entity.position) end)

pick = fn min_apart, n ->
  Enum.reduce(cells, [], fn {x, _, z} = p, acc ->
    if length(acc) < n and
         Enum.all?(acc, fn {ax, _, az} -> :math.sqrt((ax - x) ** 2 + (az - z) ** 2) >= min_apart end),
       do: [p | acc],
       else: acc
  end)
  |> Enum.reverse()
end

place = fn min_apart ->
  spots = pick.(min_apart, n_players)
  city = div(n_players, 3)
  List.duplicate(hd(spots), city) ++ Enum.take(Stream.cycle(tl(spots) ++ [hd(spots)]), n_players - city)
end

players =
  for {pos, i} <- Enum.with_index(place.(150)) do
    id = 9_800_000 + i
    guid = EntityId.player(id)
    class = Enum.at(classes, rem(i, length(classes)))

    entity = %Entity{
      guid: guid,
      type: :player,
      name: "Bench#{i}",
      level: level,
      position: pos,
      rotation: {0.0, 0.0, 0.0},
      health: 1,
      max_health: 1
    }

    character = %{
      id: id,
      name: "Bench#{i}",
      race: 1,
      sex: 0,
      flags: 0,
      class: class,
      level: level,
      faction_id: 167,
      login: false,
      equipped: Kit.gear(class, level, :quest)
    }

    :ok = Instance.enter(zone, entity, character, sink.())
    %{guid: guid, pos: pos}
  end

Process.sleep(4_000)
IO.puts("#{length(players)} players entered")

median = fn list -> list |> Enum.sort() |> Enum.at(div(length(list), 2)) end

# ---- 1. view_diff ----------------------------------------------------------------------------------------
st = :sys.get_state(pid, 180_000)
cs = st.zone_creatures
now = System.monotonic_time(:millisecond)
ppos = for {_g, e} <- st.entities, e.type == :player, do: e.position

IO.puts("\n== 1. view_diff, #{map_size(cs.creatures)} creatures, from each of #{length(ppos)} player positions (#{reps} reps) ==")

run = fn fun ->
  for pos <- ppos do
    {entering, _} = Creatures.view_diff_walk(cs, pos, 200.0, 220.0, MapSet.new(), MapSet.new(), now)
    known = MapSet.new(entering, &elem(&1, 0))
    times = for _ <- 1..reps, do: elem(:timer.tc(fn -> fun.(pos, known) end), 0)
    {median.(times), MapSet.size(known)}
  end
end

walk = run.(fn pos, known -> Creatures.view_diff_walk(cs, pos, 200.0, 220.0, known, MapSet.new(), now) end)
index = run.(fn pos, known -> Creatures.view_diff_index(cs, pos, 200.0, 220.0, known, MapSet.new(), now) end)

equal? =
  Enum.all?(ppos, fn pos ->
    {e, _} = Creatures.view_diff_walk(cs, pos, 200.0, 220.0, MapSet.new(), MapSet.new(), now)
    known = MapSet.new(e, &elem(&1, 0))

    Creatures.view_diff_walk(cs, pos, 200.0, 220.0, known, MapSet.new(), now) ==
      Creatures.view_diff_index(cs, pos, 200.0, 220.0, known, MapSet.new(), now)
  end)

mean = fn l -> Enum.sum(l) / length(l) end
us = fn r -> mean.(Enum.map(r, &elem(&1, 0))) end
IO.puts("  same answer from both: #{equal?}; creatures in view per player: #{round(mean.(Enum.map(walk, &elem(&1, 1))))}")
IO.puts("  filed as mobile (every query looks at them): #{map_size(cs.grid_mobile)}; grid cells #{map_size(cs.grid)}")
IO.puts("  walk  #{Float.round(us.(walk) / 1000, 2)} ms per call (median of reps, mean over players)")
IO.puts("  index #{Float.round(us.(index) / 1000, 2)} ms per call")
IO.puts("  one sync a second from each player: walk #{Float.round(us.(walk) * length(ppos) / 1000, 1)} ms/s, index #{Float.round(us.(index) * length(ppos) / 1000, 1)} ms/s of the zone process")

# ---- 2. the movement relay -------------------------------------------------------------------------------
move_all = fn positions ->
  for {p, pos} <- Enum.zip(players, positions), do: Instance.player_moved(zone, p.guid, pos, nil)
  :ok = Instance.sync_player_views(zone)
end

relay_run = fn ->
  before = :counters.get(counter, 1)
  # (An entity command starts with the guid of the unit it moves, which the zone checks: here the player's own.)
  relayed = for p <- players, do: {p.guid, <<p.guid::little-32, 0::size(56)-unit(8)>>}

  {t, _} =
    :timer.tc(fn ->
      for _ <- 1..relays,
          {guid, data} <- relayed,
          do: Instance.relay_from_player(zone, guid, :server_entity_command, data)

      :ok = Instance.sync_player_views(zone)
    end)

  {t, :counters.get(counter, 1) - before}
end

best = fn -> for(_ <- 1..5, do: relay_run.()) |> Enum.min_by(&elem(&1, 0)) end
IO.puts("\n== 2. #{relays} movement relays from each of #{length(players)} players (#{relays * length(players)} relays) ==")

for {label, spots} <- [{"players as placed (clusters)", Enum.map(players, & &1.pos)}, {"players spread 600 m apart", place.(600)}] do
  Application.delete_env(:bezgelor_world, :player_view)
  move_all.(spots)
  {t_off, sent_off} = best.()

  Application.put_env(:bezgelor_world, :player_view, range: 200.0)
  move_all.(spots)
  {t_on, sent_on} = best.()
  total = relays * length(players)

  IO.puts("  #{label}:")
  IO.puts("    off (zone-wide): #{Float.round(t_off / 1000, 1)} ms, #{Float.round(sent_off / total, 1)} packets per relay")
  IO.puts("    on (200/220 m):  #{Float.round(t_on / 1000, 1)} ms, #{Float.round(sent_on / total, 1)} packets per relay (#{Float.round(t_off / max(t_on, 1), 2)}x faster)")
end

Application.delete_env(:bezgelor_world, :player_view)
System.halt(0)
