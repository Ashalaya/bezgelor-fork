defmodule BezgelorWorld.Spell.FalseRetreatZoneTest do
  @moduledoc """
  False Retreat in a zone (player reports 672, 1715; `false_retreat_test.exs` has the rule): the
  first press leaps back and leaves the marker (Creature2 35444) where the Stalker stood; the
  second press leaps back to it and knocks down the foe beside it.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @pos {500.0, 10.0, 500.0}
  @yaw 0.75
  @false_retreat 23_587
  @marker 35_444

  setup do
    world_id = 941_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  defp connection do
    spawn_link(fn ->
      loop = fn loop ->
        receive do
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn) do
    player = %Entity{
      guid: EntityId.player(78),
      type: :player,
      name: "Retreater",
      level: 10,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    :ok = Instance.enter(zone, player, %{id: 78, class: 5, level: 10, faction_id: 166}, conn)
  end

  # `distance` along the player's facing (negative: behind).
  defp ahead(distance) do
    {x, y, z} = @pos
    {x - :math.sin(@yaw) * distance, y, z - :math.cos(@yaw) * distance}
  end

  defp hostile_creature(world_id, position) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        entity = %{c.entity | position: position, health: 100_000, max_health: 100_000}

        c
        |> Map.put(:entity, Map.put(entity, :properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0}))
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0})
        |> Map.put(:ai, BezgelorCore.AI.new(position, wander_enabled: false))
      end)

    guid
  end

  defp flat({x, _, z}, {px, _, pz}), do: :math.sqrt((x - px) ** 2 + (z - pz) ** 2)

  defp press(zone, n),
    do: Instance.cast_spell(zone, EntityId.player(78), %{spell4_base_id: @false_retreat, client_cast_id: n})

  defp player_position(zone) do
    {:ok, %Entity{position: position}} = Instance.get_entity(zone, EntityId.player(78))
    position
  end

  defp markers(zone) do
    state = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
    pets = get_in(state.player_info, [EntityId.player(78), :pets]) || %{}

    for {guid, _pet} <- pets,
        %{entity: %{creature_id: @marker, position: position}} <- [state.zone_creatures.creatures[guid]],
        do: position
  end

  test "the first press leaves the marker where it was, the second leaps back and knocks down the foe there",
       %{zone: zone, world_id: w} do
    previous = Application.get_env(:bezgelor_world, :false_retreat_marker)
    Application.put_env(:bezgelor_world, :false_retreat_marker, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :false_retreat_marker, previous || true) end)

    beside = hostile_creature(w, ahead(2.0))
    enter(zone, connection())
    Process.sleep(300)

    press(zone, 1)
    Process.sleep(600)

    back = player_position(zone)
    assert_in_delta flat(back, @pos), 15.0, 0.5
    assert [dropped] = markers(zone)
    assert flat(dropped, @pos) < 0.5

    press(zone, 2)
    Process.sleep(1_200)

    assert flat(player_position(zone), @pos) <= 1.6
    assert CreatureManager.get_creature(beside).entity.health < 100_000
  end
end
