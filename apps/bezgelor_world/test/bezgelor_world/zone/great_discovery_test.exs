defmodule BezgelorWorld.Zone.GreatDiscoveryTest do
  @moduledoc """
  Player report 2061 (GitHub #1269): "A Great Discovery" (Dominion 8551, Exile 7375) in Flamedancer
  Enclave, Malgrave: "the cracked floor does not break". Its one step (QuestObjective 15226, 13656 for
  the Exile) is EnterZone 1978, Exo-Lab XC42, whose places are the quest micro-instance world 1833
  (Map\\Malgrave2ElderCubeMicro), which has no content on this server. The way there is the Unstable
  Ground (Creature2 36236, a door object) at the step's marker (WorldLocation2 28512). The client offers
  it only with 7375 or 8551 taken (its prerequisiteIdAnimState 16933); its activate spell, Spell4 64956
  "Opening Sinkhole Door", is Activate and SetBusy only. Using it breaks the floor and completes the step
  where the player stands.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.UnstableGround
  alias BezgelorWorld.Zone.Instance

  @malgrave 1061
  # Beside the Unstable Ground (spawn at 2227.7, -868.5, 3765.6; its activation reaches 5 m).
  @floor {2228.5, -868.4, 3767.0}
  @floor_creature 36_236
  # Hostile units stand on and around the floor: the designed spawns of the lab's own units (Kevo 36265 for
  # 7376, the Eldan constructs 35924-35928 for 7384, placed at QuestDirection entry 773, the way into the lab)
  # and the Augmented Bucktooths (35941) 27 m and 36 m away. They killed the test's player before the 2 s cast
  # ended, so the test lays every unit near the floor down first (`calm/1`).

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp malgrave do
    start_zone(
      world_id: @malgrave,
      instance_id: 800_000 + System.unique_integer([:positive]),
      scripts: [{:creature, [@floor_creature], UnstableGround, nil}]
    )
    |> calm()
  end

  defp calm(zone) do
    for %{entity: %{guid: guid, creature_id: id}} <-
          Instance.creatures_in_range(zone, @floor, 90.0),
        id != @floor_creature do
      :ok = Instance.update_creature(zone, guid, &lay_down/1)
    end

    zone
  end

  defp lay_down(%{ai: %{} = ai} = creature), do: %{creature | ai: %{ai | state: :dead}}
  defp lay_down(creature), do: creature

  defp floor_unit(zone) do
    assert [%{entity: %{guid: guid}} = unit] = creatures_of(zone, @floor_creature, @floor, 5.0)
    {guid, unit}
  end

  defp open?(zone, unit), do: Instance.get_creature(zone, unit)[:door_open] == true

  defp objectives(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])

  test "the Unstable Ground stands shut on its prop" do
    zone = malgrave()
    {floor, unit} = floor_unit(zone)
    create = ServerEntityCreate.from_creature(unit)
    assert create.entity_type == ServerEntityCreate.door_type()
    assert create.active_prop_id == 1_966_618
    refute open?(zone, floor)
  end

  # Faction2 166 Dominion, 167 Exile: each side's quest on a character of that side.
  for {side, quest, faction} <- [{"Dominion", 8551, 166}, {"Exile", 7375, 167}] do
    test "using the Unstable Ground breaks the floor and completes A Great Discovery for a #{side} player, who stays",
         %{id: id} do
      MemoryStore.save_quest(id, %{
        id: unquote(quest),
        state: 1,
        flags: 2,
        objectives: [0],
        reset: nil
      })

      zone = malgrave()
      {floor, _unit} = floor_unit(zone)

      guid =
        enter(zone, connection(),
          id: id,
          position: @floor,
          character: [level: 45, faction_id: unquote(faction)],
          health: 10_000
        )

      collect_packets(200)

      # ClientActivateUnitCast: Spell4 64956 has a 2 s cast and no prompt.
      Instance.activate_unit(zone, guid, floor, :cast, 1)

      assert wait_until(fn -> objectives(id, unquote(quest)) == [1] end, 8_000)
      assert open?(zone, floor)
      # The lab (world 1833) has no content yet: the player is not moved.
      refute_receive {:teleport_to, _}, 1_000
    end
  end

  test "the script is bound to the Unstable Ground, which stays open 30 s" do
    assert {UnstableGround, nil} in BezgelorWorld.Script.Registry.lookup(
             :creature,
             @floor_creature
           )

    assert UnstableGround.open_ms() == 30_000
  end
end
