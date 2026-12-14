defmodule BezgelorWorld.Zone.OpeningDoorsPortalTest do
  @moduledoc """
  "Opening Doors" (quest 8870, Dominion, Illium, world 22; reports 398, 721). Its step 15938 says
  "Enter the Mysterious Portal in Illium" at WorldLocation2 40027. The portal is Creature2 50402
  "Mysterious Portal - Drusera Instance 1 - w2173 (Dominion)" (CreationTypeEnum 14, InstancePortal 79,
  type 1, a clicked portal), shown only under prerequisite 20634 (quest 8869 or 8870 accepted). The
  world database has no spawn of it; the designed spawn places it at the step's marker, and the
  instance data takes a player who uses it into world 2173 (Drusera micro instance 1).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Instances
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @portal 50_402
  @marker 40_027
  # Where the players who reported it stood (reports 398 and 721).
  @stood [{-3677.9, -851.3, -1040.6}, {-3681.6, -851.3, -1044.4}]

  setup do
    id = 71_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # The reported quest state: 15937 (travel to the portal) done, 15938 and 15939 open.
  defp on_step(id),
    do:
      MemoryStore.save_quest(id, %{
        id: 8870,
        state: 1,
        flags: 2,
        objectives: [1, 0, 0],
        reset: nil
      })

  # Quest 8870 is Dominion (faction 166) from level 22.
  defp illium(id, at) do
    zone = start_zone(world_id: 22, instance_id: 810_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 23, faction_id: 166],
        health: 100_000
      )

    collect_packets(200)
    {zone, guid}
  end

  test "the Mysterious Portal stands at the step's marker, in view of a player on the step",
       %{id: id} do
    on_step(id)
    at = marker(@marker)

    for stood <- @stood do
      {zone, guid} = illium(id, stood)

      assert [creature | _] = creatures_of(zone, @portal, at, 15.0)
      assert distance(creature.entity.position, at) < 5.0
      refute MapSet.member?(Instance.hidden_units(zone, guid), creature.entity.guid)
    end
  end

  test "clicking the Mysterious Portal takes the player through, into Drusera micro instance 1",
       %{id: id} do
    on_step(id)
    at = marker(@marker)
    {zone, guid} = illium(id, at)

    [creature | _] = creatures_of(zone, @portal, at, 15.0)
    unit = creature.entity.guid
    Instance.activate_unit(zone, guid, unit, :plain)

    assert_receive {:connection_message, {:use_portal, ^unit}}, 3_000
    assert {:ok, %{direction: :enter, world_id: 2173}} = Instances.portal(@portal)
  end
end
