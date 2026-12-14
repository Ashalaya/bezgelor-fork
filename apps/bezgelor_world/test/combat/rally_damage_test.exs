defmodule BezgelorWorld.Combat.RallyDamageTest do
  @moduledoc """
  Measures what Rally to Group Level does to a player's damage, in a real zone instance of
  Stormtalon's Lair (world 382, a level 20 dungeon): a Warrior's Relentless Strikes on a
  dummy, and a level 20 creature's auto attack on the Warrior. Three runs:

    * a level 50 Warrior in a normal run without rally: what `main` does;
    * the same Warrior in a rallied run: it should hit and be hit like a level 20;
    * a real level 20 Warrior without rally: the reference.

  Each hit is printed. Run the file on `main` and on this branch and compare: on `main` the
  rallied run is the same as the unrallied one (and the assertions below fail on that), so the
  unrallied numbers are also the check that nothing changes for an unscaled player.

      mix test test/combat/rally_damage_test.exs --include slow

  The Warrior has no gear, so the numbers are the base properties' only. Its Relentless
  Strikes is cast every 4.5 s, past the 4 s threshold window, so every cast is the first tap.
  The dummy cannot deflect; a critical hit shows as an outlier, so the comparison uses the
  smallest hit.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase,
    only: [enter_player: 3, ahead: 3, cast: 5, zone_state: 1, eventually: 3]

  alias BezgelorCore.AI
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerResources}

  @moduletag :slow
  @moduletag timeout: 120_000

  # Stormtalon's Lair: a level 20 dungeon (normal_creature_level 20).
  @stormtalon 382
  # Far from the dungeon's own spawns.
  @pos {-3000.0, 0.0, -3000.0}
  # Relentless Strikes, the Warrior's builder (Spell4Base).
  @relentless_strikes 18_309
  # A Famished Boreal Snowstalker (Yeti auto attack), set to level 20.
  @snowstalker 11_441
  @casts 3
  @gap_ms 4_500

  test "a rallied level 50 Warrior hits and is hit like a level 20 one" do
    unrallied = measure(1, "level 50, no rally (as on main)", 50, false)
    rallied = measure(2, "level 50, rallied", 50, true)
    real_20 = measure(3, "real level 20, no rally", 20, false)

    assert rallied.effective_level == 20
    assert unrallied.effective_level == nil
    assert real_20.effective_level == nil

    # Dealt: rallied is the level 20 number, well below the level 50 one.
    assert_close(
      rallied.dealt_min,
      real_20.dealt_min,
      "Relentless Strikes, rallied vs real level 20"
    )

    assert rallied.dealt_min < unrallied.dealt_min

    # Taken: rallied is the level 20 number (its mitigation is the level 20 one).
    assert_close(
      rallied.taken_min,
      real_20.taken_min,
      "auto attack taken, rallied vs real level 20"
    )
  end

  # -- helpers ---------------------------------------------------------------------------------------------

  defp measure(instance_id, label, level, rally?) do
    zone = start_dungeon(instance_id, rally?)

    player =
      enter_player(zone, instance_id, level: level, position: @pos, health: 100_000, report: false)

    mob = spawn_dummy(zone, ahead(@pos, 0.0, 3.0))
    info = zone_state(zone).player_info[player]
    effective = Map.get(info, :effective_level)

    t0 = now()

    {dealt, taken} =
      Enum.reduce(1..@casts, {[], []}, fn n, {dealt, taken} ->
        before = mob_health(zone, mob)
        cast(zone, player, @relentless_strikes, mob, n)

        hit =
          eventually(
            fn ->
              d = before - mob_health(zone, mob)
              d > 0 && d
            end,
            3_000,
            "#{label}: no hit"
          )

        taken = sample(zone, player, total(zone, player), now() + @gap_ms, t0, taken)
        {[hit | dealt], taken}
      end)

    dealt = Enum.reverse(dealt)
    taken = Enum.reverse(taken)
    taken_amounts = Enum.map(taken, &elem(&1, 1))

    IO.puts("""

    #{label}: effective level #{inspect(effective)}, max health #{player_entity(zone, player).max_health}, \
    shield max #{PlayerResources.shield_max(info)}
      Relentless Strikes dealt: #{Enum.join(dealt, ", ")} (min #{Enum.min(dealt)})
      auto attack taken (health + shield): #{Enum.map_join(taken, "  ", fn {t, d} -> "#{t}ms:#{d}" end)} \
    (min #{Enum.min(taken_amounts, fn -> 0 end)})\
    """)

    assert taken != [], "#{label}: the creature never hit"

    %{effective_level: effective, dealt_min: Enum.min(dealt), taken_min: Enum.min(taken_amounts)}
  end

  defp start_dungeon(instance_id, rally?) do
    instance = %{kind: :dungeon, owner: nil, difficulty: 0, rally: rally?, defeated: []}
    zone_data = %{id: @stormtalon, name: "Rally measure", instance: instance}
    {:ok, _} = InstanceSupervisor.start_instance(@stormtalon, instance_id, zone_data)
    ExUnit.Callbacks.on_exit(fn -> InstanceSupervisor.stop_instance(@stormtalon, instance_id) end)
    zone = {@stormtalon, instance_id}
    _ = Instance.info(zone)
    zone
  end

  # A level 20 Snowstalker with a lot of health that cannot deflect, standing still (as
  # CombatCase.spawn_creature/3, in this zone instance).
  defp spawn_dummy(zone, position) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity = %{
          c.entity
          | creature_id: @snowstalker,
            level: 20,
            health: 10_000_000,
            max_health: 10_000_000
        }

        entity =
          Map.put(entity, :properties, %{
            33 => 0.0,
            101 => 0.0,
            58 => 0.0,
            164 => 0.0,
            34 => 0.0,
            102 => 0.0
          })

        %{c | entity: entity, ai: AI.new(position, wander_enabled: false)}
        |> Map.put(:spawn_position, position)
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0, stat_overrides: []})
        |> Map.delete(:profile)
      end)

    guid
  end

  # The player's health + shield every 10 ms until `deadline`; each drop is a hit `{ms, amount}`.
  defp sample(zone, player, last, deadline, t0, acc) do
    if now() >= deadline do
      acc
    else
      Process.sleep(10)
      current = total(zone, player)
      acc = if current < last, do: [{now() - t0, last - current} | acc], else: acc
      sample(zone, player, current, deadline, t0, acc)
    end
  end

  defp total(zone, player) do
    info = zone_state(zone).player_info[player]
    player_entity(zone, player).health + round(PlayerResources.shield(info))
  end

  defp player_entity(zone, player) do
    {:ok, e} = Instance.get_entity(zone, player)
    e
  end

  defp mob_health(zone, mob), do: Instance.get_creature(zone, mob).entity.health

  defp assert_close(a, b, what) do
    assert abs(a - b) <= max(round(b * 0.05), 2), "#{what}: #{a} vs #{b}"
  end

  defp now, do: System.monotonic_time(:millisecond)
end

