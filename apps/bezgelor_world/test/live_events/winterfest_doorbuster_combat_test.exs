defmodule BezgelorWorld.LiveEvents.WinterfestDoorbusterCombatTest do
  @moduledoc """
  Can a player's weapon break what the Doorbuster asks them to break (SuperMall in the Sky, world 3094,
  public event 679)? The four store doors (Creature2 68250, 68329, 68331, 68333) stand in faction 218 and
  the presents (68190, 68373, 68374, 68375) in faction 988. The station is played with the player's own
  abilities, so a real cast (Kick, a Warrior's) has to hurt both, for an Exile and for a Dominion shopper.
  That neither fights back is in `BezgelorWorld.LiveEvents.WinterfestDoorbusterTest`.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it.
  setup do
    BezgelorWorld.SuperMallOpen.open()
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  @mall 3094
  @kick 38_017
  @doors [68_250, 68_329, 68_331, 68_333]
  @presents [68_190, 68_373, 68_374, 68_375]
  # Like every creature, a door or a present deflects a hit now and then (1.6% and 2%, from the client's
  # tables): a kick that does nothing is tried again, and one that never does anything fails.
  @kicks 3

  defp unit(zone, creature_id) do
    [unit | _] = creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0)
    unit
  end

  # A creature's health: the zone keeps creatures apart from the players. A unit that is gone has none left.
  defp health(zone, creature_id, guid) do
    case Enum.find(
           creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0),
           &(&1.entity.guid == guid)
         ) do
      nil -> 0
      unit -> unit.entity.health
    end
  end

  # A shopper of its own for each kick: Kick's cost and cooldown are the caster's.
  defp shopper(zone, faction) do
    enter(zone, connection(),
      id: 976_700_000 + System.unique_integer([:positive]),
      position: {552.8, -907.5, 400.0},
      luck: false,
      health: 100_000,
      character: [level: 50, faction_id: faction]
    )
  end

  # Kick covers seven metres in front of the caster: stand two metres off and face the unit.
  defp kick(zone, player, unit) do
    {x, y, z} = unit.entity.position
    {dx, _, dz} = BezgelorWorld.CombatCase.ahead({0.0, 0.0, 0.0}, 0.0, 2.0)
    move(zone, player, {x - dx, y, z - dz})

    Instance.cast_spell(zone, player, %{
      spell4_base_id: @kick,
      tier: 1,
      target_id: unit.entity.guid
    })
  end

  for {name, faction} <- [{"an Exile", 167}, {"a Dominion", 166}] do
    test "#{name} shopper's ability hurts each store door and each kind of present" do
      zone =
        start_zone(
          world_id: @mall,
          instance_id: 4_800 + unquote(faction),
          scripts: [
            {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
            {:map, [@mall], BezgelorWorld.Scripts.Winterfest.Doorbuster, nil}
          ],
          instance: %{kind: :expedition, difficulty: 0, defeated: []}
        )

      units = for creature <- @doors ++ @presents, do: unit(zone, creature)

      unhurt = fn ->
        Enum.filter(
          units,
          &(health(zone, &1.entity.creature_id, &1.entity.guid) >= &1.entity.health)
        )
      end

      for _ <- 1..@kicks do
        for unit <- unhurt.(), do: kick(zone, shopper(zone, unquote(faction)), unit)
        eventually(fn -> unhurt.() == [] end, 3_000)
      end

      hurt =
        for %{entity: %{creature_id: creature, guid: guid, health: before}} <- units do
          now = health(zone, creature, guid)
          {creature, now < before, before, now}
        end

      assert for({creature, false, _, _} <- hurt, do: creature) == [],
             "a player's Kick did nothing to these: #{inspect(hurt)}"

      # The recordings show doors of 21.6k health and presents of 7.2k.
      for {creature, _, before, _} <- hurt do
        shown = if creature in @doors, do: 21.6, else: 7.2
        assert_in_delta before / 1_000, shown, 0.05, "creature #{creature} has #{before} health"
      end
    end
  end
end
