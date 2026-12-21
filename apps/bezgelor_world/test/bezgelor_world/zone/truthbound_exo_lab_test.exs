defmodule BezgelorWorld.Zone.TruthboundExoLabTest do
  @moduledoc """
  "The Ascendant Champion" (5398, Dominion, Whitevale, level 23): "Use the Eldan Teleporter in the
  Truthbound Encampment to find Cyros and the Truthbound Harbinger". The portal (Creature2 59861) stood in the
  encampment and led nowhere, so every player on the quest was held at its first step.

  The client's data puts the fight in a map of its own, World 1318 (`Map/TruthboundAscendancy`, WorldZone
  1288): step 8051 is entering that zone, and the Harbinger's marker (WorldLocation2 16955) is in it.
  `truthbound-exo-lab.json` is the room; what is derived and what is a guess is said there and in
  docs/design/designed-values.md ("Truthbound Exo-Lab").

  Through the real handlers; the test process is the player's connection.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorCore.EntityId
  alias BezgelorData.Instances, as: Data
  alias BezgelorData.Store
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Death, DesignedSpawns, Instances, ObjectiveTeleports}
  alias BezgelorWorld.Instances.{Manager, Rules}
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog, Relations}
  alias BezgelorWorld.Zone.{Instance, InstanceHooks, InstanceSupervisor, PortalPads}

  @moduletag timeout: 300_000

  @quest 5398
  @lab 1318
  @whitevale 51
  @portal_in 59_861
  @portal_out 59_862
  @harbinger 23_419
  @cyros 22_461
  @cluster [23_381, 23_383, 23_384]
  @toric 23_457

  defp marker(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp spawns do
    for d <- InstanceHooks.spawn_defs(Data.for_world(@lab), :normal),
        into: %{},
        do: {d.creature_id, List.to_tuple(d.position)}
  end

  describe "the data" do
    test "world 1318 is a small quest map that starts on its teleporter pad" do
      doc = Data.for_world(@lab)
      assert doc["slug"] == "truthbound-exo-lab"
      assert Data.validate(doc) == []
      assert Rules.kind(@lab) == :micro
      assert Rules.instanced?(@lab)
      assert %{position: at, world_location_id: 17_279} = Data.start(doc)
      assert distance(at, marker(17_279)) < 0.01
    end

    test "the portal in the encampment leads in without a dialog, the one inside leads out; both are walked into" do
      assert {:ok, %{direction: :enter, world_id: @lab, dialog: false}} =
               Instances.portal(@portal_in)

      assert {:ok, %{direction: :exit}} = Instances.portal(@portal_out)

      for id <- [@portal_in, @portal_out] do
        assert PortalPads.walk_in?(id)
        refute PortalPads.clickable_portal?(id)

        # No quest lights it: it works for anyone of the portal's level, with the quest, done or dropped.
        assert PortalPads.lit_rule(id) == nil
      end
    end

    test "the Harbinger stands on the step's marker, the others on ours" do
      at = spawns()

      assert Enum.sort(Map.keys(at)) ==
               Enum.sort([@harbinger, @cyros, @portal_out | @cluster])

      assert distance(at[@harbinger], marker(16_955)) < 0.01
      assert distance(at[@portal_out], marker(16_868)) < 0.01
    end

    test "nobody stands near the landing: the nearest enemy is more than 17 m away" do
      %{position: landing} = Data.start(Data.for_world(@lab))
      at = spawns()

      nearest =
        for(id <- [@harbinger, @cyros | @cluster], do: distance(at[id], landing)) |> Enum.min()

      assert_in_delta nearest, 18.0, 0.1

      # The way out is behind the landing, farther than its trigger reaches and nearer than any enemy.
      out = distance(at[@portal_out], landing)
      assert out > PortalPads.radius_of(@portal_out)
      assert out < nearest
    end

    test "both portals have a trigger a player can walk into: their model has a hit radius of 0" do
      for portal <- [@portal_in, @portal_out], do: assert(PortalPads.radius_of(portal) == 4.0)
    end

    test "the Harbinger no longer stands outside; Toric Antevian, who takes the quest, does" do
      ids = DesignedSpawns.creature_ids(@whitevale)
      refute MapSet.member?(ids, @harbinger)
      assert MapSet.member?(ids, @toric)
      assert @toric in Relations.receivers(@quest)

      # No other quest asks for the Harbinger.
      asking =
        for row <- Store.list(:quest_objectives),
            row.type == 2 and row.data == @harbinger,
            do: row[:id] || row[:ID]

      assert asking == [7969]
    end

    test "no teleporter entry is needed for the step any more" do
      refute Map.has_key?(ObjectiveTeleports.all().by_quest, @quest)
    end
  end

  # -- through the handlers ----------------------------------------------------------

  setup do
    before =
      {Application.get_env(:bezgelor_world, :death_penalty),
       Application.get_env(:bezgelor_world, :death_overrides)}

    on_exit(fn ->
      {penalty, overrides} = before

      if penalty,
        do: Application.put_env(:bezgelor_world, :death_penalty, penalty),
        else: Application.delete_env(:bezgelor_world, :death_penalty)

      Application.put_env(:bezgelor_world, :death_overrides, overrides || %{})
    end)

    :ok
  end

  defp player(level \\ 23) do
    {:ok, account} =
      Accounts.create_account("lab#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "LabRealm", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {x, y, z} = marker(17_278)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Labtester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 166,
        level: level,
        world_id: @whitevale,
        world_zone_id: 1175,
        location_x: x - 12.0,
        location_y: y,
        location_z: z
      })

    MemoryStore.reset(character.id)

    # Whitevale's world is a whole continent: let its zone load before anyone enters it.
    {:ok, pid} =
      case InstanceSupervisor.start_instance(@whitevale, 1, %{id: @whitevale, name: "Alizar"}) do
        {:ok, pid} -> {:ok, pid}
        {:error, {:already_started, pid}} -> {:ok, pid}
      end

    :sys.get_state(pid, 120_000)

    on_exit(fn ->
      MemoryStore.reset(character.id)

      for {world, id} <- Enum.map(Instances.list(), & &1.key) ++ [{@whitevale, 1}] do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {character, state}
  end

  # The quest as the players who were held have it: accepted, nothing done.
  defp hold_quest(character, objectives \\ [0, 0], state \\ 1) do
    MemoryStore.save_quest(character.id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: objectives,
      reset: nil
    })
  end

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    enter_world(state)
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, packets, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(packets)
    # The instance occupancy cast reaches the Manager before the next call.
    _ = Manager.call(:list)
    state
  end

  defp guid(character), do: EntityId.player(character.id)

  defp position(state, character) do
    {:ok, entity} = Instance.get_entity(state.session_data.zone_key, guid(character))
    entity.position
  end

  # The player walks through `points`; the connection knows where they are, as it does from their moves.
  defp walk(state, character, points) do
    key = state.session_data.zone_key
    for p <- points, do: Instance.player_moved(key, guid(character), p, nil)
    _ = Instance.info(key)
    put_in(state.session_data.entity.position, List.last(points))
  end

  # The portal the player has just walked into is used, as their connection does.
  defp through(state) do
    assert_receive {:use_portal, unit}, 3_000
    {packets, state} = Instances.portal_interact(state, unit)
    assert state.session_data[:pending_teleport], "portal refused: #{inspect(packets)}"
    enter_world(state)
  end

  defp walk_in(state, character) do
    {x, y, z} = at = marker(17_278)
    state |> walk(character, [{x - 12.0, y, z}, {x - 7.0, y, z}, at]) |> through()
  end

  # From anywhere inside, back over the landing and into the portal behind it.
  defp walk_out(state, character) do
    %{position: landing} = Data.start(Data.for_world(@lab))

    # (The zone sees a move only when the position changes, and the first one arms the portals the player is
    # outside of: a step forward, then back.)
    {x, y, z} = landing
    state |> walk(character, [{x, y, z + 1.5}, landing, marker(16_868)]) |> through()
  end

  defp assert_at_the_portal(state, character) do
    assert state.session_data.zone_key == {@whitevale, 1}
    assert distance(position(state, character), marker(17_278)) < 3.0
  end

  defp assert_inside(state, character) do
    assert {@lab, instance} = state.session_data.zone_key
    assert instance > 1
    %{position: landing} = Data.start(Data.for_world(@lab))
    assert distance(position(state, character), landing) < 0.5
  end

  defp objectives(character),
    do: get_in(MemoryStore.dump(character.id), [:quests, @quest, :objectives])

  defp quest_state(character),
    do: get_in(MemoryStore.dump(character.id), [:quests, @quest, :state])

  defp unit(state, creature_id) do
    state.session_data.zone_key
    |> Instance.creatures_in_range({2.8, -227.0, 30.0}, 200.0, true)
    |> Enum.find(&(&1.entity.creature_id == creature_id))
  end

  defp kill(state, character, creature_id) do
    %{entity: %{guid: creature}} = unit(state, creature_id)

    assert {:ok, :killed, _} =
             Instance.damage_creature(
               state.session_data.zone_key,
               creature,
               guid(character),
               10_000_000
             )
  end

  test "a player held at the first step walks in, kills the Harbinger, walks out and hands in, without dropping the quest" do
    {character, state} = player()
    hold_quest(character)
    state = log_in(state, character)
    assert objectives(character) == [0, 0]

    # Standing in front of it changes nothing.
    refute_receive {:use_portal, _}, 300

    state = walk_in(state, character)
    assert_inside(state, character)
    wait_until(fn -> objectives(character) == [1, 0] end)

    # Arriving does not send them back out.
    refute_receive {:use_portal, _}, 500

    # The others are no part of the step (their count is our choice); the Harbinger is all of it.
    for id <- @cluster, do: kill(state, character, id)
    kill(state, character, @cyros)
    Process.sleep(100)
    assert objectives(character) == [1, 0]

    kill(state, character, @harbinger)
    wait_until(fn -> objectives(character) == [1, 1] end)
    assert quest_state(character) == QuestLog.state(:achieved)

    state = walk_out(state, character)
    assert_at_the_portal(state, character)

    # Outside they are not taken straight back in.
    {x, y, z} = position(state, character)
    state = walk(state, character, [{x, y, z}, {x + 0.3, y, z}])
    refute_receive {:use_portal, _}, 500

    # Toric Antevian stands in the encampment and takes it.
    toric = marker(16_345)
    state = walk(state, character, [toric])

    assert Enum.any?(
             Instance.creatures_in_range({@whitevale, 1}, toric, 15.0, true),
             &(&1.entity.creature_id == @toric)
           )

    Instance.quest_complete({@whitevale, 1}, guid(character), @quest, 0, false)
    wait_until(fn -> quest_state(character) == QuestLog.state(:completed) end)
    _ = state
  end

  describe "nobody is stuck inside" do
    test "the way out works from the first moment, with nothing done" do
      {character, state} = player()
      hold_quest(character)
      state = state |> log_in(character) |> walk_in(character)
      assert_inside(state, character)

      state = walk_out(state, character)
      assert_at_the_portal(state, character)
      assert objectives(character) == [1, 0]

      # And back in again: they step away from the portal first.
      {x, y, z} = marker(17_278)
      state = walk(state, character, [{x - 12.0, y, z}])
      state = walk_in(state, character)
      assert_inside(state, character)
    end

    test "a player without the quest walks in and out, and gets no credit for anything inside" do
      {character, state} = player()
      state = state |> log_in(character) |> walk_in(character)
      assert_inside(state, character)

      kill(state, character, @harbinger)
      Process.sleep(300)
      refute_received {:"$gen_cast", {:send_packet, :server_quest_objective_update, _}}
      assert quest_state(character) == nil

      state = walk_out(state, character)
      assert_at_the_portal(state, character)
      assert quest_state(character) == nil
    end

    test "a player who handed the quest in can go in and out, and it stays handed in" do
      {character, state} = player()
      hold_quest(character, [1, 1], QuestLog.state(:completed))
      state = state |> log_in(character) |> walk_in(character)
      assert_inside(state, character)
      state = walk_out(state, character)
      assert_at_the_portal(state, character)
      assert quest_state(character) == QuestLog.state(:completed)
    end

    test "the portal's minimum level, 6, is let in; one below is refused and stays outside" do
      {character, state} = player(6)
      state = state |> log_in(character) |> walk_in(character)
      assert_inside(state, character)
      state = walk_out(state, character)
      assert_at_the_portal(state, character)
      _ = Connection.leave_world(state)

      {character, state} = player(5)
      state = log_in(state, character)
      {x, y, z} = at = marker(17_278)
      state = walk(state, character, [{x - 12.0, y, z}, {x - 7.0, y, z}, at])
      assert_receive {:use_portal, unit}, 3_000
      {packets, state} = Instances.portal_interact(state, unit)
      assert [{:server_generic_error, _}] = packets
      refute state.session_data[:pending_teleport]
      assert state.session_data.zone_key == {@whitevale, 1}
    end

    test "a player who drops the quest inside walks out" do
      {character, state} = player()
      hold_quest(character)
      state = state |> log_in(character) |> walk_in(character)
      Instance.quest_abandon(state.session_data.zone_key, guid(character), @quest)
      wait_until(fn -> quest_state(character) in [nil, QuestLog.state(:abandoned)] end)

      state = walk_out(state, character)
      assert_at_the_portal(state, character)
    end

    test "a player who dies inside wakes on the landing, clear of the enemies, and walks out" do
      Application.put_env(:bezgelor_world, :death_penalty, :gentle)
      Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 0})

      {character, state} = player()
      hold_quest(character)
      state = state |> log_in(character) |> walk_in(character)
      key = state.session_data.zone_key

      state = walk(state, character, [{2.8, -226.8, 48.0}])
      assert {:ok, :killed} = Instance.death_admin(key, guid(character), :kill)
      Instance.resurrect(key, guid(character), Death.flag(:holocrypt))
      assert_receive {:teleport_to, %{source: :holocrypt, world_id: @lab} = location}, 5_000

      %{position: landing} = Data.start(Data.for_world(@lab))
      assert distance(location.position, landing) < 0.5

      {:ok, _packets, state} = BezgelorProtocol.Teleport.teleport_to(state, location)
      state = enter_world(state)
      assert state.session_data.zone_key == key
      refute_receive {:use_portal, _}, 300

      state = walk_out(state, character)
      assert_at_the_portal(state, character)
    end

    test "a player who logs out inside comes back inside and walks out" do
      {character, state} = player()
      hold_quest(character)
      state = state |> log_in(character) |> walk_in(character)
      key = state.session_data.zone_key

      state = Connection.leave_world(state)
      _ = Manager.call(:list)
      character = Characters.get_character(character.id)
      state = log_in(state, character)
      assert state.session_data.zone_key == key

      state = walk_out(state, character)
      assert_at_the_portal(state, character)
    end

    test "a player who was inside when the server stopped logs in at the portal outside" do
      {character, state} = player()
      hold_quest(character)
      state = state |> log_in(character) |> walk_in(character)
      key = state.session_data.zone_key
      wait_until(fn -> objectives(character) == [1, 0] end)

      # A new server has none of the old one's instances; the player's place and way back are in the database.
      state = Connection.leave_world(state)
      _ = Manager.call(:list)
      :ok = Instances.force_reset(key)
      InstanceSupervisor.stop_instance(@lab, elem(key, 1))

      character = Characters.get_character(character.id)
      assert character.world_id == @lab
      state = log_in(state, character)
      assert_at_the_portal(state, character)

      # The step stays done, and the room can be entered again for the Harbinger.
      assert objectives(character) == [1, 0]
      {x, y, z} = marker(17_278)
      state = walk(state, character, [{x - 12.0, y, z}])
      state = walk_in(state, character)
      assert_inside(state, character)
      assert unit(state, @harbinger)
    end
  end

  describe "for one player" do
    test "the fights come one after the other: hitting one leaves the next at rest" do
      {character, state} = player()
      hold_quest(character)
      state = state |> log_in(character) |> walk_in(character)
      key = state.session_data.zone_key

      hit = fn id ->
        Instance.damage_creature(key, unit(state, id).entity.guid, guid(character), 1)
      end

      fighting = fn id -> map_size(Map.get(unit(state, id).ai, :threat_table, %{})) > 0 end

      # Nobody notices a player on the landing.
      Process.sleep(2_000)
      for id <- [@harbinger, @cyros | @cluster], do: refute(fighting.(id), "#{id} fights")

      # The first group, from 12 m: neither Cyros nor the Harbinger joins.
      state = walk(state, character, [{2.8, -227.5, 12.0}])
      hit.(23_381)
      Process.sleep(2_000)
      assert fighting.(23_381)
      refute fighting.(@cyros)
      refute fighting.(@harbinger)

      for id <- @cluster, do: kill(state, character, id)
      hit.(@cyros)
      Process.sleep(2_000)
      assert fighting.(@cyros)
      refute fighting.(@harbinger)
    end
  end
end
