defmodule BezgelorWorld.Shiphand.InfestationDamageTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  # A map script the test signals to spawn one hostile creature at a level.
  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Shiphand.InfestationDamageTest do
  @moduledoc """
  Measures the damage of Infestation's Cyclopean Parasite and the medbay holdout's Lashing Terror in a real zone instance (ScriptCase): spawn one boss, pull it,
  keep only the ability being measured, and read the player's health every 10 ms. Prints each hit; run the same
  file on two branches (main: damage_scale 0.08, this branch: 1.0) and compare. The player has no armor or
  shield, so a hit is the formula's number before mitigation.

  The expected numbers are the archived ability pages' coefficients times the creature's Assault Power and its
  attack stat (about twice the Assault Power): Datacube (the Jabbithole archive) lists both.

      mix test test/shiphand/infestation_damage_test.exs
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Shiphand.InfestationDamageTest.Spawner

  @cyclopean 26_833
  @fiend 53_820

  # (the normal mode's creature level, infestation.json "level")
  @level 21
  @hp 10_000_000
  @boss_at {0.0, 0.0, 0.0}
  @player_at {2.0, 0.0, 0.0}

  test "Cyclopean Parasite: auto attack (Swing/Swipe, coefficient 0.55; about 254 before mitigation at Assault Power 231)" do
    measure(@cyclopean, "auto attack", [], true, 8_000)
  end

  test "Cyclopean Parasite: Corrosive Filth (coefficient 1.969; about 910)" do
    measure(@cyclopean, "Corrosive Filth", ["Corrosive Filth"], false, 10_000)
  end

  test "Cyclopean Parasite: Muck Rake (coefficients 0.837, 0.914, 1.941; about 387, 422, 897)" do
    measure(@cyclopean, "Muck Rake", ["Muck Rake"], false, 10_000)
  end

  test "Lashing Terror (Creature2 53820, the medbay holdout's boss): Slashing Frenzy and Tainted Frenzy" do
    measure(@fiend, "Slashing Frenzy", ["Slashing Frenzy"], false, 10_000)
    measure(@fiend, "Tainted Frenzy", ["Tainted Frenzy"], false, 10_000)
  end

  # -- helpers ---------------------------------------------------------------------------------------------

  # The boss's encounter spec as the registry binds it (main: the generic runner; this branch: the Cyclopean's own
  # module, whose argument is the same spec), with only the abilities in `keep`, each first after 500 ms and then
  # every 4 s, and the auto attack on or off.
  defp spec(creature_id, keep, auto?) do
    spec =
      Registry.lookup(:creature, creature_id)
      |> Enum.find_value(fn {_m, s} -> if is_map(s) and Map.has_key?(s, :abilities), do: s end) ||
        flunk("no encounter bound to #{creature_id}")

    abilities =
      spec.abilities
      |> Enum.filter(&(&1.name in keep))
      |> Enum.with_index()
      |> Enum.map(fn {a, i} -> %{a | index: i, first_ms: 500, every_ms: 4_000, jitter_ms: 0} end)

    %{spec | abilities: abilities, auto_attack: auto?, stationary: true}
  end

  # Spawn the boss, pull it, read the player's health every 10 ms for `ms`; print and return the hits.
  defp measure(creature_id, label, keep, auto?, ms) do
    spec = spec(creature_id, keep, auto?)
    zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [creature_id], Encounter, spec}])
    player = enter(zone, connection(), position: @player_at, health: @hp, luck: false, character: [level: 20])
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, @boss_at, @level}})

    boss = eventually(fn -> List.first(creatures_of(zone, creature_id, @boss_at, 5.0)) end, 3_000)
    assert boss, "the boss did not spawn: #{inspect(script_errors(zone), limit: 3)}"
    {:ok, :damaged, _} = damage(zone, boss.entity.guid, player, 1)

    t0 = now()
    hits = sample(zone, player, health(zone, player), t0, t0 + ms, [])
    scale = spec |> Map.get(:tuning, %{}) |> Map.get("normal", %{}) |> Map.get(:damage_scale)
    report(boss.entity.name, label, scale, hits)
    assert hits != [], "#{label}: no hit in #{ms} ms"
    hits
  end

  defp sample(zone, player, last, t0, deadline, acc) do
    if now() >= deadline do
      Enum.reverse(acc)
    else
      Process.sleep(10)
      current = health(zone, player)
      acc = if current < last, do: [{now() - t0, last - current} | acc], else: acc
      sample(zone, player, current, t0, deadline, acc)
    end
  end

  defp report(name, label, scale, hits) do
    amounts = Enum.map(hits, &elem(&1, 1))
    gaps = hits |> Enum.map(&elem(&1, 0)) |> Enum.chunk_every(2, 1, :discard) |> Enum.map(fn [a, b] -> b - a end)

    IO.puts("""

    #{name} #{label} (damage_scale #{inspect(scale)}): #{length(hits)} hits, min #{Enum.min(amounts, fn -> 0 end)}, \
    max #{Enum.max(amounts, fn -> 0 end)}, mean #{mean(amounts)}, mean gap #{mean(gaps)} ms
      #{Enum.map_join(hits, "  ", fn {t, d} -> "#{t}ms:#{d}" end)}\
    """)
  end

  defp mean([]), do: 0
  defp mean(xs), do: round(Enum.sum(xs) / length(xs))

  defp health(zone, player) do
    {:ok, e} = Instance.get_entity(zone, player)
    e.health
  end

  defp now, do: System.monotonic_time(:millisecond)
end
