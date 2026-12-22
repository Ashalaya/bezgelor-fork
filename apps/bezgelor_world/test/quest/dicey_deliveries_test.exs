defmodule BezgelorWorld.Quest.DiceyDeliveriesTest do
  @moduledoc """
  Dicey Deliveries, the Winterfest daily of Thayd (Exile 9758) and Illium (Dominion 9759). A player
  puts on the Delivery Worker's Uniform (QuestObjective 21177 Exile / 21178 Dominion, SucceedCSI on
  the uniform 67652 / 67866), delivers packages to the eight package recipients (18688 Thayd, 18728
  Illium: ActivateEntity, `data` 0, count 8, TargetGroup 12220 / 12256), and is re-outfitted if the
  uniform comes off (18733 / 18730). Turned in at the delivery clerk (creature 67511), the quest pays
  10 ColdCash (Quest2Reward 9374 / 9375, type 3 objectId 9).

  The units stand only while Winterfest is on (`designed_live_event_spawns.json`,
  `events.winterfest.spawns`). The quests are two of the holiday dailies the rotation offers, so the
  test moves the wall clock (`BezgelorCore.WallClock`) to a day that offers the quest — on any other
  day the giver does not offer it and the accept is refused (`Quest.HolidayDailies`). The test looks
  for a day among the next 14, which covers the rotation with room to spare: a side's six dailies are
  two groups (one of two offering one a day, one of four offering two), each drawn in id order and
  turned by one a day, so every daily comes up within four days.

  Presentation, as the client's tables give it (Spell4 76240 Exile / 76588 Dominion, the uniform's
  activate spell, whose four rows are ActionBarSet 23, Activate 7, DisguiseOutfit 112 and
  UnitPropertyModifier 11): the outfit is Creature2OutfitInfo 10465 (head 7921 in slot 3, chest 7922
  in slot 4), worn over the player's gear with ServerEntityVisualUpdate; the delivery bar is
  ActionBarShortcutSet 1574 (Exile) / 1575 (Dominion), shown by its ActionBarSet in shortcut set 1;
  and the spell's own ServerSpellGo goes out. All three are checked below. The client has no sound or
  animation row for these spells: the uniform's look is the outfit, and its cast is instant.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.WallClock
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityVisualUpdate
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{HolidayDailies, MemoryStore, QuestLog}

  @exile_quest 9758
  @dominion_quest 9759
  @exile 167
  @dominion 166
  @thayd 51
  @illium 22
  @cold_cash 9

  # The uniform's activate spell and the outfit and bar it puts on the player (Spell4Effects
  # effectType 112 DisguiseOutfit dataBits00, effectType 23 ActionBarSet dataBits00 / dataBits02).
  @exile_uniform_spell 76_240
  @dominion_uniform_spell 76_588
  @exile_bar 1_574
  @dominion_bar 1_575
  # The bar's slot (ActionSetLib.CodeEnumShortcutSet 0, the delivery vehicle's; `effect.dataBits02` 1).
  @bar_slot 0

  # The delivery clerk who gives and receives both quests (WorldLocation2 48356 Thayd, 48492 Illium).
  @clerk 67_511
  @clerk_at_thayd {3745.33, -837.962, -1654.21}
  @clerk_at_illium {-3501.77, -884.964, -953.068}

  # The uniform the player puts on, at its marker.
  @exile_uniform 67_652
  @exile_uniform_at {3745.74, -840.391, -1650.84}
  @dominion_uniform 67_866
  @dominion_uniform_at {-3500.78, -884.964, -958.333}

  # The package recipients of each city (TargetGroup 12220 / 12256), each on one of the objective's
  # markers (worldLocationsIdIndicator00-03; Illium's four share WorldLocation2 48630).
  @thayd_recipients [67_660, 67_671, 67_674, 67_676]
  @illium_recipients [67_677, 678_67, 67_868, 67_869]

  # The deliveries each step counts (QuestObjective 18688 / 18728 count 8).
  @deliveries 8

  setup do
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :live_events, ["winterfest"])
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)
    Application.delete_env(:bezgelor_world, :live_event_overrides)
    LiveEvents.override("winterfest", :on)

    clock = WallClock.offset()

    on_exit(fn ->
      WallClock.reset!()
      LiveEvents.override("winterfest", :auto)

      for {key, value} <- before do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    {:ok, clock: clock}
  end

  # Move the clock onto a day on which the rotation offers `quest_id`, out of the next fortnight,
  # from one reading of the clock (so a run across the 10:00 UTC reset still lands on that day).
  defp offered_day!(quest_id, faction) do
    now = WallClock.now()

    day =
      Enum.find_value(1..14, fn offset ->
        at = DateTime.add(now, offset, :day)

        if quest_id in HolidayDailies.offers(faction, at, QuestLog.new()), do: at
      end) || flunk("the rotation never offers #{quest_id} for #{faction} in the next 14 days")

    WallClock.put_offset!(WallClock.offset_to_day(day, now))
    day
  end

  defp objectives(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{})[:objectives]

  defp quest_state(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{})[:state]

  defp cold_cash(id), do: get_in(MemoryStore.dump(id), [:currency, @cold_cash]) || 0

  # The character id this test plays, fresh per test (the store is an ETS table of its own).
  defp setup_character(zone) do
    id = 975_800_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {id, zone}
  end

  test "Exile: put on the uniform, deliver to the eight recipients in Thayd, hand in for 10 ColdCash",
       %{clock: _clock} do
    day = offered_day!(@exile_quest, @exile)
    assert HolidayDailies.offered?(@exile_quest, day)

    # The real open world, instance 1: a live event's units stand on an open world's instance 1
    # (`Zone.LiveEventHooks.sync/1`). `ScriptCase.start_zone/1` stops it when the test ends, and
    # the module is not async, so no other test holds it while this one runs.
    zone = start_zone(world_id: @thayd, instance_id: 1)
    {id, _} = setup_character(zone)

    {x, y, z} = @clerk_at_thayd

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 12, faction_id: @exile, race: 1]
      )

    collect_packets(300)

    [%{entity: %{guid: clerk}}] = creatures_of(zone, @clerk, @clerk_at_thayd, 5.0)
    Instance.entity_interact(zone, guid, clerk)
    Instance.quest_accept(zone, guid, @exile_quest)
    assert eventually(fn -> quest_state(id, @exile_quest) == 1 end, 5_000), "accepted"

    # Step 1: the Delivery Worker's Uniform. It is a ClientSideInteraction; the client's window is
    # answered yes. Putting it on is the spell's outfit (DisguiseOutfit 10465), its delivery bar
    # (ActionBarSet, set 1574) and the RavelSignal the client plays.
    {ux, uy, uz} = @exile_uniform_at
    Instance.player_moved(zone, guid, {ux, uy, uz}, nil)
    [uniform] = creatures_of(zone, @exile_uniform, @exile_uniform_at, 2.0)
    packets = press_with_csi(zone, guid, uniform.entity.guid)

    assert eventually(fn -> Enum.at(objectives(id, @exile_quest), 0) == 1 end, 8_000),
           "the uniform is on: #{inspect(objectives(id, @exile_quest))}"

    # The outfit and the bar come in the packets after the cast: the visual update once the wardrobe
    # is read back (a cast later than the bar), so the wait covers the zone's own quiet.
    assert_worn_as_delivery_worker(
      packets ++ collect_packets(2_000),
      guid,
      @exile_uniform_spell,
      @exile_bar
    )

    # The eight deliveries: each of the four markers holds two package recipients (the objective
    # counts 8 and its TargetGroup holds 4; the second stands on the marker's ring).
    deliver(zone, guid, id, @exile_quest, @thayd_recipients)

    assert eventually(fn -> quest_state(id, @exile_quest) == 2 end, 8_000),
           "achieved: #{inspect(objectives(id, @exile_quest))}"

    # Step 3, the re-outfit warning (18733), is done with the deliveries.
    assert Enum.at(objectives(id, @exile_quest), 2) == 1

    # Hand in at the clerk.
    Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)
    Instance.quest_complete(zone, guid, @exile_quest, 0, false)
    assert eventually(fn -> quest_state(id, @exile_quest) == 3 end, 8_000), "handed in"
    assert eventually(fn -> cold_cash(id) == 10 end, 5_000), "10 ColdCash"

    assert script_errors(zone) == []
  end

  test "Dominion: the same in Illium, where all four recipients share one marker",
       %{clock: _clock} do
    day = offered_day!(@dominion_quest, @dominion)
    assert HolidayDailies.offered?(@dominion_quest, day)

    zone = start_zone(world_id: @illium, instance_id: 1)
    {id, _} = setup_character(zone)

    {x, y, z} = @clerk_at_illium

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 12, faction_id: @dominion, race: 35]
      )

    collect_packets(300)

    [%{entity: %{guid: clerk}}] = creatures_of(zone, @clerk, @clerk_at_illium, 5.0)
    Instance.entity_interact(zone, guid, clerk)
    Instance.quest_accept(zone, guid, @dominion_quest)
    assert eventually(fn -> quest_state(id, @dominion_quest) == 1 end, 5_000), "accepted"

    {ux, uy, uz} = @dominion_uniform_at
    Instance.player_moved(zone, guid, {ux, uy, uz}, nil)
    [uniform] = creatures_of(zone, @dominion_uniform, @dominion_uniform_at, 2.0)
    packets = press_with_csi(zone, guid, uniform.entity.guid)

    assert eventually(fn -> Enum.at(objectives(id, @dominion_quest), 0) == 1 end, 8_000),
           "the uniform is on: #{inspect(objectives(id, @dominion_quest))}"

    assert_worn_as_delivery_worker(
      packets ++ collect_packets(2_000),
      guid,
      @dominion_uniform_spell,
      @dominion_bar
    )

    deliver(zone, guid, id, @dominion_quest, @illium_recipients)

    assert eventually(fn -> quest_state(id, @dominion_quest) == 2 end, 8_000),
           "achieved: #{inspect(objectives(id, @dominion_quest))}"

    # Step 3 (18730) too: the quest is done when all of it is, not only the deliveries.
    assert Enum.at(objectives(id, @dominion_quest), 2) == 1

    Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)
    Instance.quest_complete(zone, guid, @dominion_quest, 0, false)
    assert eventually(fn -> quest_state(id, @dominion_quest) == 3 end, 8_000), "handed in"
    assert eventually(fn -> cold_cash(id) == 10 end, 5_000), "10 ColdCash"

    assert script_errors(zone) == []
  end

  # The uniform's presentation, as the client's own tables give it: the Delivery Worker's outfit
  # over the player's gear (ServerEntityVisualUpdate with the outfit's head and chest visuals), the
  # delivery bar in the vehicle slot, and the spell's RavelSignal in its ServerSpellGo.
  defp assert_worn_as_delivery_worker(packets, guid, spell, bar) do
    visuals =
      for {:server_entity_visual_update, data} <- packets,
          {unit, item_visuals} = visual_update(data),
          unit == guid,
          do: item_visuals

    assert visuals != [], "no ServerEntityVisualUpdate for the player"

    # Creature2OutfitInfo 10465: slot 3 (ArmorHead) display 7921, slot 4 (ArmorChest) display 7922.
    assert Enum.any?(visuals, &({3, 7_921, 0, 0} in &1)),
           "the outfit's head is not worn: #{inspect(visuals)}"

    assert Enum.any?(visuals, &({4, 7_922, 0, 0} in &1)),
           "the outfit's chest is not worn: #{inspect(visuals)}"

    bars = for {:server_show_action_bar, data} <- packets, do: data

    assert bar_payload(bar, guid) in bars,
           "the delivery bar #{bar} is not shown: #{inspect(bars)}"

    # The spell itself went out (its outfit and bar are its effects; the client has no sound or
    # animation row for it: its four rows are ActionBarSet 23, Activate 7, DisguiseOutfit 112 and
    # UnitPropertyModifier 11).
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1)),
           "no ServerSpellGo for the uniform's spell #{spell}"
  end

  # The unit and its visuals of a ServerEntityVisualUpdate, read as the packet's own reader reads
  # them (the writer and the reader are one layout, as the client's parser checks).
  defp visual_update(data) do
    {:ok, packet, _reader} = ServerEntityVisualUpdate.read(PacketReader.new(data))

    {packet.unit_id, packet.item_visuals}
  end

  # A ServerShowActionBar payload: `{shortcut_set, set_id, unit}`.
  defp bar_payload(set, unit) do
    {:ok, writer} =
      BezgelorProtocol.Packets.World.Housing.ServerShowActionBar.write(
        %BezgelorProtocol.Packets.World.Housing.ServerShowActionBar{
          shortcut_set: @bar_slot,
          shortcut_set_id: set,
          unit_id: if(set == 0, do: 0, else: unit)
        },
        BezgelorProtocol.PacketWriter.new()
      )

    BezgelorProtocol.PacketWriter.to_binary(writer)
  end

  # The eight deliveries, as a player makes them: stand two metres from each package recipient on
  # the floor of its marker and use it. Each counts once (a used unit counts once until it
  # respawns), so the objective's eight need eight units standing: the four the client's TargetGroup
  # names, twice each, on the four markers (`tools/designed_spawns/live_event_top_ups.py`).
  #
  # The floor of a marker is where the design placed the first unit of that creature there, not the
  # marker's own height and not the client's terrain: a city district is a storey over its ground
  # (Illium's WorldLocation2 48630 hangs 14.6 m under its plaza), and the unit the design placed is
  # the one a player reaches. A recipient standing anywhere else (a top-up that kept the marker's
  # height) is out of the client's reach from the floor and fails here, which is the failure the
  # top-up rows themselves are checked for (`apps/bezgelor_data/test/live_event_spawns_test.exs`).
  defp deliver(zone, guid, id, quest, creature_ids) do
    # The recipients standing in the zone, wherever the event put them (the zone is the capital).
    units =
      for {_guid, unit} <- :sys.get_state(zone_pid(zone)).zone_creatures.creatures,
          Map.get(unit.entity, :creature_id) in creature_ids,
          do: unit

    assert length(units) >= @deliveries,
           "#{length(units)} package recipients stand for the eight deliveries"

    for unit <- units do
      {x, y, z} = unit.entity.position
      at = {x + 2.0, floor_of(zone, unit.entity.creature_id, {x, y, z}), z}

      assert :ok =
               BezgelorWorld.Zone.ReachLog.check(
                 :activate,
                 at,
                 {x, y, z},
                 unit.entity.creature_id,
                 nil,
                 nil
               ),
             "the package recipient #{unit.entity.guid} at #{inspect({x, y, z})} is out of reach " <>
               "from the floor of its marker, #{inspect(at)}"

      Instance.player_moved(zone, guid, at, nil)
      Instance.entity_interact(zone, guid, unit.entity.guid)
      _ = Instance.info(zone)
    end

    assert objectives(id, quest) |> Enum.at(1) == @deliveries,
           "eight deliveries: #{inspect(objectives(id, quest))}"
  end

  # Where the design placed the unit of `creature_id` standing at `position`: the floor a player reaches it
  # on. The city's captured places put the same recipient on several storeys (Illium's streets and plazas
  # differ by up to 34 m), so each unit has its own floor, found by its own spawn row. (The check that a
  # top-up copy keeps its source's height is `apps/bezgelor_data/test/live_event_spawns_test.exs`.)
  defp floor_of(zone, creature_id, {x, _y, z}) do
    %{position: [_, y, _]} =
      zone
      |> zone_world()
      |> LiveEvents.spawn_defs()
      |> Enum.filter(&(&1.creature_id == creature_id))
      |> Enum.min_by(fn %{position: [px, _, pz]} -> (px - x) * (px - x) + (pz - z) * (pz - z) end)

    y
  end

  defp zone_world({world, _instance}), do: world

  defp zone_pid({world, instance}),
    do: BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, {world, instance})

  # ClientActivateUnitCast, with the ClientSideInteraction window answered yes as the client does;
  # returns the packets the spell sent.
  defp press_with_csi(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
        collect_packets(1_500)
    after
      2_000 -> flunk("no ServerSpellStart for the ClientSideInteraction of unit #{unit}")
    end
  end
end
