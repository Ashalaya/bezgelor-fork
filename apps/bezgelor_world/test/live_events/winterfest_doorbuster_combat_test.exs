defmodule BezgelorWorld.LiveEvents.WinterfestDoorbusterCombatTest do
  @moduledoc """
  Can a player's weapon break what the Doorbuster asks them to break (SuperMall in the Sky, world 3094,
  public event 679)? The four store doors (Creature2 68250, 68329, 68331, 68333) stand in faction 218 and
  the presents (68190, 68373, 68374, 68375) in faction 988. The station is played with the player's own
  abilities, so a real cast (Kick, a Warrior's) has to hurt both, for an Exile and for a Dominion shopper,
  and neither may fight back: a door and a present are no opponents.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  @mall 3094
  @kick 38_017
  @doors [68_250, 68_329, 68_331, 68_333]
  @presents [68_190, 68_373, 68_374, 68_375]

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

  defp player_health(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity.health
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
          instance: %{kind: :expedition, difficulty: 0, defeated: []}
        )

      player =
        enter(zone, connection(),
          position: {552.8, -907.5, 400.0},
          luck: false,
          health: 100_000,
          character: [level: 50, faction_id: unquote(faction)]
        )

      _ = Instance.info(zone)
      own = player_health(zone, player)

      hurt =
        for creature <- @doors ++ @presents do
          unit = unit(zone, creature)
          before = health(zone, creature, unit.entity.guid)

          # Kick has a cooldown, so press it again until it lands (or ten seconds have passed).
          hit? =
            Enum.any?(1..10, fn _ ->
              kick(zone, player, unit)
              eventually(fn -> health(zone, creature, unit.entity.guid) < before end, 1_000)
            end)

          {creature, hit?, before, health(zone, creature, unit.entity.guid)}
        end

      assert for({creature, false, _, _} <- hurt, do: creature) == [],
             "a player's Kick did nothing to these: #{inspect(hurt)}"

      # Nothing in the stores fights back.
      assert player_health(zone, player) >= own
    end
  end
end
