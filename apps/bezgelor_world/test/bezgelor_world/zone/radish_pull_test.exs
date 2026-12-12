defmodule BezgelorWorld.Zone.RadishPullTest do
  @moduledoc """
  Challenge 521, Everything's Coming Up Radishes (player report 2453): the Wiggleroot Radish
  (33717) has three activate spells behind prerequisites (38434 at two or more stacks of the
  Gardner's Grip aura, 38433 at one, 37176 with none). The client casts the first slot whose
  prerequisite holds (WildStar64.exe 0x14046c580); the server cast the first slot with a spell,
  so a first pull cast 38434 and never 37176, the Spell4 the challenge counts.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  # A Wiggleroot Radish spawn, world 51.
  @radish {3097.159, -961.6768, -2555.105}

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone = start_zone(world_id: 51, instance_id: 900_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "a first pull casts the radish's first-pull spell, 37176", %{id: id, zone: zone} do
    guid = enter(zone, connection(), id: id, position: @radish, character: [level: 3], health: 1_000)
    collect_packets(300)

    radish = zone |> creatures_of(33_717, @radish, 400.0) |> List.first()
    assert radish != nil, "no Wiggleroot Radish near the spawn"

    collect_packets(100)
    Instance.activate_unit(zone, guid, radish.entity.guid)
    assert_receive {:sent, :server_spell_start, start, _}, 3_000

    assert <<_cast::little-32, 37_176::little-32, _::binary>> = start,
           "a pull with no Gardner's Grip stack must start 37176"
  end

  defp grip(zone, guid, stacks) do
    pid = GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))

    :sys.replace_state(pid, fn state ->
      aura = %{
        spell4_id: 38_432,
        stacks: stacks,
        effect_unique_id: 1,
        caster_guid: guid,
        expires_at: nil,
        effects: [],
        type: 0
      }

      update_in(state.player_info[guid], &Map.put(&1, :auras, %{1 => aura}))
    end)
  end

  defp press(zone, guid, radish) do
    collect_packets(100)
    Instance.activate_unit(zone, guid, radish.entity.guid)
    assert_receive {:sent, :server_spell_start, <<_cast::little-32, spell::little-32, _::binary>>, _}, 3_000
    spell
  end

  defp setup_radish(zone, id) do
    guid = enter(zone, connection(), id: id, position: @radish, character: [level: 3], health: 1_000)
    collect_packets(300)
    radish = zone |> creatures_of(33_717, @radish, 400.0) |> List.first()
    assert radish != nil
    {guid, radish}
  end

  test "one stack of Gardner's Grip casts the second pull, 38433", %{id: id, zone: zone} do
    {guid, radish} = setup_radish(zone, id)
    grip(zone, guid, 1)
    assert press(zone, guid, radish) == 38_433
  end

  test "two stacks of Gardner's Grip cast the third pull, 38434", %{id: id, zone: zone} do
    {guid, radish} = setup_radish(zone, id)
    grip(zone, guid, 2)
    assert press(zone, guid, radish) == 38_434
  end

  test "with the switch off the first slot, 38434, is cast whatever the stacks", %{id: id, zone: zone} do
    Application.put_env(:bezgelor_world, :activate_slot_prerequisites, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :activate_slot_prerequisites) end)
    {guid, radish} = setup_radish(zone, id)
    assert press(zone, guid, radish) == 38_434
  end
end
