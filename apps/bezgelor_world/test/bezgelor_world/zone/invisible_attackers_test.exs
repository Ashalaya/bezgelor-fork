defmodule BezgelorWorld.Zone.InvisibleAttackersTest do
  @moduledoc """
  Issue 1008, "Invisible enemies or NPCs attack players", checked at each reported place.

    * Report 183 (Crimson Isle, Mondo's Beachhead, a level 3 Dominion character), report 363
      (Everstar Grove, Elderoot Refuge, a level 4 Exile: "an invisible Dominion patrol ship that
      could be killed but never appeared") and report 461 (Auroria, Greystone Hill, a level 12
      Dominion character whose target was Creature2 13573, in combat). The units the client draws
      with the invisible model (`Art\\NPC\\InvisibleMan\\InvisibleMan.m3`) are hazards and flavor
      units: at 363, Creature2 68850 "Invisible Airstrike Location - Defile - Enviormental Hazard",
      shown as "Dominion Patrolship"; at 461, 13573 "Greystone Burrower - M210 - Invisible Creature
      - Flavor", shown as "Greystone Burrow". Report 183 has none within view of where the player
      stood; the nearest is the Crimson Isle rock fall unit (24552, about 290 m away), the attacker
      of report 682. They had the humanoid sword swing and aggroed while unseen; the auto-attack
      table now gives the invisible model none, so they neither aggro nor swing
      (`InvisibleUnitsTest`). Checked for every such unit of the three zones.
    * Report 2441 (Exo-Site N22, Celestion): the Augmented Scientist Clones (Creature2 32791)
      showed only their names. Their create carried VisualEffect 21486, which attaches
      `Invisible_Despawn.m3` three seconds later and never ends; it is no longer sent
      (`CreatureVisualEffectsTest`).

  These read the extracted client tables and the captured spawns.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.Zone.CreatureCombat

  @exile 167
  @dominion 166
  @non_player 0

  # {report, world, where the reporter stood, the reporter's faction and level}
  @reports [
    {183, 870, {-8240.4, -994.4, -233.3}, @dominion, 3},
    {363, 990, {-374.3, -906.6, -3347.1}, @exile, 4},
    {461, 22, {-2404.9, -864.4, -961.2}, @dominion, 12}
  ]

  # Within the distance at which the client is sent a creature.
  @near 200.0

  @clone 32_791
  @celestion 51
  @despawn_effects [21_486, 25_795]

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp position(spawn), do: spawn.position |> Enum.map(&(&1 * 1.0)) |> List.to_tuple()

  # The captured non-player spawns of `world`, within `radius` of `at`.
  defp nearby(world, at, radius) do
    {:ok, zone} = Store.get_creature_spawns(world)

    Enum.filter(
      zone.creature_spawns,
      &((Map.get(&1, :entity_type) || @non_player) == @non_player and
          dist(position(&1), at) <= radius)
    )
  end

  # Drawn with the invisible model: by its Creature2ModelInfo, else by the display it was captured with.
  defp invisible?(spawn) do
    case Store.get(:creatures, spawn.creature_id) do
      {:ok, %{model_info_id: model}} when is_integer(model) and model > 0 ->
        match?({:ok, %{family: "invisible"}}, Store.get(:creature_auto_attacks, model))

      {:ok, _} ->
        match?(
          {:ok, %{family: "invisible"}},
          Store.get(:creature_display_attacks, spawn[:display_info] || 0)
        )

      _ ->
        false
    end
  end

  defp creature_state(spawn) do
    %{
      entity: %Entity{
        guid: 1,
        type: :creature,
        creature_id: spawn.creature_id,
        display_info: spawn[:display_info] || 0,
        outfit_info: spawn[:outfit_info] || 0,
        level: 10,
        health: 100,
        max_health: 100
      },
      ai: AI.new({0.0, 0.0, 0.0}),
      spawn_def: %{
        faction1: spawn[:faction1],
        faction2: spawn[:faction2],
        entity_type: @non_player
      }
    }
  end

  defp reporter_beside(faction, level),
    do: %{
      10 => %{
        position: {3.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: faction,
        level: level,
        alive?: true,
        connection: nil
      }
    }

  test "the units named in reports 363 and 461 stand where those players were" do
    for {report, creature_id} <- [{363, 68_850}, {461, 13_573}] do
      {^report, world, at, _faction, _level} = List.keyfind(@reports, report, 0)
      spawns = world |> nearby(at, @near) |> Enum.filter(&(&1.creature_id == creature_id))
      assert spawns != [], "report #{report}: no captured #{creature_id} within #{@near} m"
      assert Enum.all?(spawns, &invisible?/1)
    end
  end

  test "no unit drawn invisible in a reported zone aggroes on or swings at that player" do
    for {report, world, at, faction, level} <- @reports do
      invisible = world |> nearby(at, :infinity) |> Enum.filter(&invisible?/1)
      assert invisible != [], "report #{report}: no invisible unit in world #{world}"

      fighting =
        for spawn <- invisible,
            state = creature_state(spawn),
            CreatureCombat.auto_attacks(spawn.creature_id, spawn[:display_info]) != [] or
              CreatureCombat.combatant?(state) or
              CreatureCombat.aggro_target(state, reporter_beside(faction, level), {0.0, 0.0, 0.0}) !=
                nil,
            uniq: true,
            do: spawn.creature_id

      assert fighting == [], "report #{report}: invisible units that fight: #{inspect(fighting)}"
    end
  end

  test "the Exo-Site N22 clones are created without a despawn effect" do
    {:ok, zone} = Store.get_creature_spawns(@celestion)
    clones = Enum.filter(zone.creature_spawns, &(&1.creature_id == @clone))
    assert clones != []

    for spawn <- clones do
      state =
        spawn
        |> creature_state()
        |> Map.put(:template, %{display_info: spawn.display_info, max_health: 100, level: 11})

      opcodes = state |> CreatureView.packets_for() |> Enum.map(&elem(&1, 0))

      assert :server_entity_create in opcodes
      refute :server_spell_visual_list_add in opcodes
    end

    refute Enum.any?(BezgelorData.CreatureVisualEffects.get(@clone), &(&1 in @despawn_effects))
  end
end
