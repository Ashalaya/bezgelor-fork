defmodule BezgelorWorld.Quest.PowerConverterJumpTest do
  @moduledoc """
  GitHub #1032, "If It Ain't Broke, Break It" (4908, Galeras, Skywind Ruins): moving through an Eldan
  Power Converter gave no jump boost, and the step "Gain a jump boost by moving through an Eldan Power
  Converter" (QuestObjective 7140) was not done by it.

  The step's map markers (WorldLocation2 14261 to 14263) stand within 1.5 m of the three Eldan Power
  Sources of the ruins (Creature2 23739, 23741, 23742; no activate spell). The quest's own boost is
  Spell4 27050 "Q4908 Super Jump Spell" (Draft of Primal Air: JumpHeight x7, GravityMultiplier x0.5,
  MoveSpeedMultiplier x2 for 15 s, and the Wind Cushion fall protection), the self-cast twin of the
  27916 that "Q4908 Jump Apply" (27915) hands out within 3 m. Each Power Source is an on-foot speed pad
  of that spell (designed, docs/design/designed-values.md, "Speed pads").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.SpeedPads

  # Galeras is in world 51 (Alizar), as is Algoroc: its zone loads thousands of spawns.
  @moduletag timeout: 240_000

  @world 51
  @quest 4908
  @converters [23_739, 23_741, 23_742]
  # The Power Source at WorldLocation2 14262, where reports 2451 and 2593 were made.
  @converter 23_741
  @boost 27_050
  # UnitProperty2 JumpHeight; a player's base is 2.5.
  @jump_height 129

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone = start_zone(world_id: @world, instance_id: 840_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "each Eldan Power Source is an on-foot pad of the quest's jump boost" do
    for creature <- @converters do
      assert %{spell4_id: @boost, on_foot: true, activates: true} = SpeedPads.record(creature)
    end
  end

  test "moving through a Power Converter gives the jump boost and does the step", %{
    id: id,
    zone: zone
  } do
    accept(id)
    {x, y, z} = converter(zone)
    guid = enter(zone, connection(), id: id, position: {x - 6.0, y, z}, character: [level: 18])
    Instance.player_moved(zone, guid, {x + 6.0, y + 0.5, z}, nil)

    assert eventually(fn -> has?(zone, guid, @boost) end, 4_000),
           "no jump boost: #{inspect(auras(zone, guid))}"

    values = property_values(collect_packets(300))
    assert_in_delta values[@jump_height], 2.5 * 7.0, 0.01

    assert eventually(
             fn ->
               match?(%{objectives: [1 | _]}, Enum.find(MemoryStore.load(id), &(&1.id == @quest)))
             end,
             5_000
           ),
           "the jump boost step was not done: #{inspect(MemoryStore.load(id))}"
  end

  test "walking past a Power Converter, out of its reach, gives nothing", %{id: id, zone: zone} do
    accept(id)
    {x, y, z} = converter(zone)

    guid =
      enter(zone, connection(), id: id, position: {x - 6.0, y, z + 6.0}, character: [level: 18])

    Instance.player_moved(zone, guid, {x + 6.0, y, z + 6.0}, nil)
    Process.sleep(500)
    refute has?(zone, guid, @boost)
  end

  # -- helpers --------------------------------------------------------------------------------

  defp converter(zone) do
    assert [%{entity: %{position: position}} | _] =
             creatures_of(zone, @converter, {5679.9, -1003.6, -2992.9}, 20.0)

    position
  end

  defp accept(id),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [0, 0, 0, 0],
        reset: nil
      })

  defp auras(zone, guid), do: Instance.spell_state(zone, guid)[:auras] || []
  defp has?(zone, guid, spell), do: Enum.any?(auras(zone, guid), &(&1.spell4_id == spell))

  # The last value sent for each property: unit uint32, count 8 bits, then property 8 bits,
  # base float32, value float32.
  defp property_values(packets) do
    for {:server_entity_properties_update,
         <<_unit::little-32, 1, property, _base::little-float-32, value::little-float-32,
           _::binary>>} <- packets,
        into: %{},
        do: {property, value}
  end
end
