defmodule BezgelorWorld.Quest.AcademyAwardGroupCreditTest do
  @moduledoc """
  "Academy Award" (quest 9777, objective 18742, KillCreature of Wrathbone `data` 67944, count 1) from an
  item worn in a run of Protogames Academy: the kills that the first fix (TargetGroup 12310's two forms,
  1.2.1) still did not count, in a real zone instance.

    * a GROUP run where another member lands the killing blow while the holder stands beside it, and where
      the holder is across the arena when it falls;
    * the quest taken while the instance runs (the worn item put on inside it), so its log entry comes from
      the zone rather than from the world entry.

  Quest credit and kill experience follow different rules (docs/design/designed-values.md, Groups): inside an
  instance every party member there takes the quest credit of a kill, dead or alive, near or far; the kill's
  experience still goes only to members alive and within 100 units, as in the open world.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  import BezgelorWorld.ScriptCase,
    only: [connection: 0, connection: 1, enter: 3, script_errors: 1, start_zone: 0, start_zone: 1]

  alias BezgelorCore.EntityId
  alias BezgelorData.Instances
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorDb.{Repo, WornCache}
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.Instance

  @quest 9777
  # An item of ItemImbuement 39 (Item2Imbuement 50596), the Protogames Academy gear.
  @item 50_596
  @normal 67_944
  @veteran 71_226
  # Where Wrathbone rises in the Review Zone (`routes.scenes.wrathbone` of the instance data).
  @wrathbone_at {-15_824.51, -895.4, -29_586.21}
  # A creature whose kill gives experience at the members' level (the Snowstalker of the combat tests).
  @experience_foe 11_441

  setup do
    on_exit(fn ->
      for cid <- Process.get(:academy_characters, []), do: MemoryStore.reset(cid)
    end)

    :ok
  end

  defp character!(prefix) do
    account = create_account(prefix)

    character =
      create_character!(account.id, %{level: 15, class: 4, world_id: 426, world_zone_id: 647})

    Process.put(:academy_characters, [character.id | Process.get(:academy_characters, [])])
    character
  end

  defp wear!(character) do
    Repo.insert!(%InventoryItem{
      character_id: character.id,
      item_id: @item,
      container_type: :equipped,
      slot: 16
    })

    WornCache.invalidate(character.id)
    character
  end

  defp quest(id), do: QuestLog.quest_state(memory_log(id), @quest)

  defp progress(id) do
    case MemoryStore.dump(id).quests[@quest] do
      %{objectives: [progress | _]} -> progress
      _ -> nil
    end
  end

  defp memory_log(id),
    do: id |> MemoryStore.dump() |> Map.get(:quests, %{}) |> Map.values() |> QuestLog.new()

  defp group!(zone, members) do
    [leader | rest] = members

    for %{id: cid, guid: guid, name: name} <- members do
      Groups.player_online(cid, %{
        name: name,
        faction: 167,
        race: 1,
        class: 4,
        sex: 0,
        level: 15,
        path: 0,
        guid: guid,
        connection: self(),
        world_id: elem(zone, 0),
        world_zone_id: 0,
        instance_id: elem(zone, 1),
        position: @wrathbone_at,
        health: 1000,
        health_max: 1000
      })
    end

    Groups.sync() |> then(fn _ -> :ok end)

    for %{id: cid, name: name} <- rest do
      Groups.request(:invite, [leader.id, name, System.monotonic_time(:millisecond)])
      Groups.sync()
      Groups.request(:invite_response, [cid, Groups.group_id(leader.id), true])
      Groups.sync()
    end

    on_exit(fn ->
      Groups.request(:leave, [leader.id, Groups.group_id(leader.id) || 0, true])
      Groups.sync()
      for %{id: cid} <- members, do: Groups.player_offline(cid)
    end)

    assert Enum.sort(Groups.members(leader.id)) == Enum.sort(Enum.map(members, & &1.id))
    :ok
  end

  # The dungeon instance the group runs (its spawns come from the map script, not the zone's).
  defp dungeon_zone,
    do: start_zone(instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []})

  # A connection whose packets reach the test tagged with `tag`, so each member's are told apart.
  defp tagged_connection(tag) do
    test = self()
    connection(spawn_link(fn -> relay(test, tag) end))
  end

  defp relay(test, tag) do
    receive do
      msg -> send(test, {tag, msg})
    end

    relay(test, tag)
  end

  # Drop the experience packets sent so far (the boss's kill and the quest's completion).
  defp flush_experience do
    receive do
      {_tag, {:sent, :server_experience_gained, _, _}} -> flush_experience()
    after
      200 -> :ok
    end
  end

  # The kill experience (ServerExperienceGained, ExpReason KillCreature 2) the member tagged `tag` was sent.
  defp kill_experience(tag, wait \\ 300) do
    receive do
      {^tag,
       {:sent, :server_experience_gained,
        <<_xp::little-32, _rest::little-32, _::little-32, 2::little-32, _::binary>>, _}} ->
        [:gained | kill_experience(tag)]
    after
      wait -> []
    end
  end

  # Two members in one instance: the holder of the quest and its groupmate.
  defp run(prefix) do
    zone = dungeon_zone()
    {world, _} = zone
    holder = wear!(character!(prefix <> "holder"))
    mate = wear!(character!(prefix <> "mate"))
    holder_guid = enter(zone, tagged_connection(:holder), id: holder.id, position: @wrathbone_at)
    mate_guid = enter(zone, tagged_connection(:mate), id: mate.id, position: @wrathbone_at)

    %{
      zone: zone,
      world: world,
      holder: %{id: holder.id, guid: holder_guid, name: holder.name},
      mate: %{id: mate.id, guid: mate_guid, name: mate.name}
    }
  end

  describe "a group run" do
    test "another member's killing blow counts for the holder" do
      %{zone: zone, world: world, holder: holder, mate: mate} = run("blow")
      assert quest(holder.id) == QuestLog.state(:accepted)
      assert progress(holder.id) == 0
      :ok = group!(zone, [holder, mate])

      boss = spawn_creature(world, @wrathbone_at, creature_id: @normal, health: 10, level: 10)
      {:ok, :killed, _} = Instance.damage_creature(zone, boss, mate.guid, 100)

      assert progress(holder.id) == 1, "the holder was not credited"
      assert quest(holder.id) == QuestLog.state(:completed)
      assert script_errors(zone) == []
    end

    test "the holder's own killing blow counts" do
      %{zone: zone, world: world, holder: holder, mate: mate} = run("own")
      :ok = group!(zone, [holder, mate])

      boss = spawn_creature(world, @wrathbone_at, creature_id: @normal, health: 10, level: 10)
      {:ok, :killed, _} = Instance.damage_creature(zone, boss, holder.guid, 100)

      assert progress(holder.id) == 1
      assert quest(holder.id) == QuestLog.state(:completed)
      assert script_errors(zone) == []
    end

    test "counts when the holder is dead when the boss falls" do
      %{zone: zone, world: world, holder: holder, mate: mate} = run("dead")
      :ok = group!(zone, [holder, mate])
      assert {:ok, :killed} = Instance.death_admin(zone, holder.guid, :kill)

      boss = spawn_creature(world, @wrathbone_at, creature_id: @normal, health: 10, level: 15)
      {:ok, :killed, _} = Instance.damage_creature(zone, boss, mate.guid, 100)

      assert progress(holder.id) == 1, "the dead holder was not credited"
      assert quest(holder.id) == QuestLog.state(:completed)

      # (the quest credit, not the kill's experience: that stays with the living members near it.
      # Checked on a creature that gives experience at this level.)
      flush_experience()

      foe =
        spawn_creature(world, @wrathbone_at, creature_id: @experience_foe, health: 10, level: 15)

      {:ok, :killed, _} = Instance.damage_creature(zone, foe, mate.guid, 100)
      assert kill_experience(:mate, 3_000) != [], "the killer gained no experience"
      assert kill_experience(:holder) == [], "the dead holder gained the kill's experience"
      assert script_errors(zone) == []
    end

    test "counts when the holder stands across the arena when the boss falls" do
      %{zone: zone, world: world, holder: holder, mate: mate} = run("away")
      :ok = group!(zone, [holder, mate])
      # (the Review Zone is a wide arena: the holder is across it, out of the fight)
      {x, y, z} = @wrathbone_at
      Instance.player_moved(zone, holder.guid, {x + 140.0, y, z}, nil)

      boss = spawn_creature(world, @wrathbone_at, creature_id: @normal, health: 10, level: 15)
      {:ok, :killed, _} = Instance.damage_creature(zone, boss, mate.guid, 100)

      assert progress(holder.id) == 1, "the holder was not credited"
      assert quest(holder.id) == QuestLog.state(:completed)

      # (the quest credit, not the kill's experience: that stays with the members near it.
      # Checked on a creature that gives experience at this level.)
      flush_experience()

      foe =
        spawn_creature(world, @wrathbone_at, creature_id: @experience_foe, health: 10, level: 15)

      {:ok, :killed, _} = Instance.damage_creature(zone, foe, mate.guid, 100)
      assert kill_experience(:mate, 3_000) != [], "the killer gained no experience"
      assert kill_experience(:holder) == [], "the far holder gained the kill's experience"
      assert script_errors(zone) == []
    end
  end

  describe "the quest taken inside the instance" do
    test "the worn item put on in the instance gives the quest, and the kill counts" do
      zone = dungeon_zone()
      {world, _} = zone
      holder = character!("late")
      holder_guid = enter(zone, connection(), id: holder.id, position: @wrathbone_at)

      # (nothing asking for it is worn yet: the log has no such quest)
      assert quest(holder.id) == nil

      # (the gear goes on inside the instance)
      wear!(holder)
      Instance.items_changed(zone, holder_guid, :all)
      _ = Instance.info(zone)

      assert quest(holder.id) == QuestLog.state(:accepted), "the instance did not give the quest"
      assert progress(holder.id) == 0

      boss = spawn_creature(world, @wrathbone_at, creature_id: @normal, health: 10, level: 10)
      {:ok, :killed, _} = Instance.damage_creature(zone, boss, holder_guid, 100)

      assert progress(holder.id) == 1
      assert quest(holder.id) == QuestLog.state(:completed)
      assert script_errors(zone) == []
    end
  end

  describe "the instance data" do
    test "places Wrathbone under both of the ids the objective's kill may be of" do
      instance = Instances.get("protogames-academy")
      assert instance != nil

      placed = fn difficulty ->
        for s <- Instances.spawns(instance, difficulty),
            s.creature_id in [@normal, @veteran],
            do: s.creature_id
      end

      assert placed.(:normal) == [@normal], "Wrathbone (normal) stands nowhere"
      assert placed.(:veteran) == [@veteran], "Wrathbone (veteran) stands nowhere"

      # (his assessment's phase is the one the map script spawns for him)
      for {difficulty, id} <- [{:normal, @normal}, {:veteran, @veteran}] do
        assert Enum.any?(
                 Instances.phase_spawns(instance, difficulty, 7),
                 &(&1.creature_id == id)
               ),
               "phase 7 places no #{id} at #{difficulty} difficulty"
      end

      # The map script spawns the boss of an assessment from the instance's encounters, by difficulty: both
      # ids must be there for the form a run spawns.
      encounters = Map.new(instance["encounters"], &{&1["id"], &1["creature_id"]})
      assert encounters["wrathbone"] == %{"normal" => @normal, "veteran" => @veteran}

      # The objective's TargetGroup lists both forms: the group the credit rule reads.
      assert 12_310 in BezgelorWorld.Quest.Relations.target_groups(@normal)
      assert @veteran in BezgelorData.Paths.target_group_creatures(12_310)
    end
  end
end
