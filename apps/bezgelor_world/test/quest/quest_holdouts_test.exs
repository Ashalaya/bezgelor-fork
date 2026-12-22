defmodule BezgelorWorld.Quest.QuestHoldoutsTest do
  @moduledoc """
  Quest steps that are a holdout (`BezgelorData.QuestHoldouts`, `BezgelorWorld.Scripts.QuestHoldouts`): "Defend the
  Gate" (4954, Galeras, #1294) and "Ravenous Dusk" (6900, Celestion, #1332). Their CompleteEvent step was read as
  naming a public event the server does not run, so its marker did it and no enemy came. Recordings show a holdout:
  three waves, the holdout window, and the step done when the last wave is dead. "Gallow's Departed" (4023, Algoroc,
  #1513) adds attackers who run in from points of their own, a wave that comes a while after it is announced, and
  what the mourners say. "Trial of Strength" (6340, Wilderrun, #1398) adds attackers who give up instead of dying.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerPathSoldierHoldOutNextWave
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.{CreatureCombat, PlayerQuests}

  @gate 4954
  @gate_step 7260
  @dusk 6900
  @dusk_step 12_928
  @charge 32_826
  @memorial 4023
  @memorial_step 5281

  @soldier 19_174
  @cadet 19_694
  @ghoul 33_741
  @wight 33_742
  @malignant 33_743
  @carver 17_974
  @pounder 17_975
  @breaker 17_976
  @gunner 17_977
  # Chronicler Holt, who speaks at the memorial, and the mourners
  @holt 17_748
  @citizens [17_750, 17_751, 17_752, 17_753, 17_754]
  @trial 6340
  @trial_step 9747
  @sword 47_853
  @aspirant 28_301
  @petitioner 40_266
  # Varonia Cazalon's hologram
  @varonia 48_936
  @holotable 48_939
  # "Soldier Holdout Ring - Global Soldier Holdout Unit"
  @ring 16_585

  # Kit Brinny, 33 m from the holdout's marker (WorldLocation2 14672), where the recording's player fights.
  @kit {4629.0, -847.7, -2366.7}
  @at_charge {3846.0, -837.5, -2455.0}
  @far_away {4300.0, -847.0, -2300.0}

  @success 9
  @fail_time 1
  @fail_death 6
  @fail_leave 5

  # How long a test waits for what has to come (ms). Only one that fails waits that long: a busy machine is slow.
  @patience 30_000

  describe "the data" do
    test "each record is a quest's step of type 25 whose event is a holdout with that many waves" do
      assert Enum.map(QuestHoldouts.all(), & &1.objective_id) |> Enum.sort() == [
               @memorial_step,
               @gate_step,
               @trial_step,
               @dusk_step
             ]

      for h <- QuestHoldouts.all() do
        {:ok, info} = Info.get(h.quest_id)
        assert %{type: 25, data: event} = Enum.find(info.objectives, &(&1.id == h.objective_id))
        assert h.event == event

        waves =
          for w <- Store.list(:path_soldier_event_waves), w.pathSoldierEventId == event, do: w

        # (event 92 has each of its three waves three times over: the client counts an index once)
        assert waves |> Enum.map(& &1.waveIndex) |> Enum.uniq() |> length() == length(h.waves),
               h.name

        assert h.provenance in ["reference", "derived", "guess"] and h.basis != ""
      end
    end

    test "the attackers are the rows the client's tables describe as the quest's holdout" do
      for h <- QuestHoldouts.all(), %{spawns: spawns} <- h.waves, {creature, count} <- spawns do
        {:ok, row} = Store.get_creature_full(creature)

        # (the trial's are "Vigilant Aspirant - Wilderrun - Q6340  - Trial of Courage" and the like)
        named = if h.quest_id == @trial, do: "Q#{h.quest_id}", else: "Q#{h.quest_id} Holdout"
        assert row.description =~ named, "#{h.name}: #{creature}"
        assert count > 0
      end
    end

    test "the times and the place are the client's" do
      assert %{
               initial_spawn_time: 8_500,
               max_time_between_waves: 30_000,
               max_event_time: 180_000,
               type: 0
             } =
               gate = QuestHoldouts.get(@gate_step)

      assert gate.world == 51
      assert distance(gate.position, {4659.67, -855.47, -2377.45}) < 0.1

      assert %{initial_spawn_time: 3_000, max_time_between_waves: 35_000, max_event_time: 180_000} =
               QuestHoldouts.get(@dusk_step)
    end

    test "every world with a holdout runs the script" do
      for world <- QuestHoldouts.all() |> Enum.map(& &1.world) |> Enum.uniq() do
        assert Enum.any?(
                 Registry.lookup(:map, world),
                 &match?({BezgelorWorld.Scripts.QuestHoldouts, _}, &1)
               ),
               "world #{world}"
      end
    end
  end

  describe "what does the step" do
    test "not its marker, and not the public event that has the same number" do
      for h <- QuestHoldouts.all() do
        {:ok, info} = Info.get(h.quest_id)
        step = Enum.find_index(info.objectives, &(&1.id == h.objective_id))
        objective = Enum.at(info.objectives, step)
        refute ObjectiveRules.event_stand_in?(objective), h.name
        refute ObjectiveRules.location_objective?(objective), h.name

        progress =
          for {o, i} <- Enum.with_index(info.objectives),
              do: if(i < step, do: Info.max_progress(o), else: 0)

        quest = %{id: h.quest_id, state: 1, flags: 0, objectives: progress, reset: nil}
        log = %QuestLog{quests: %{h.quest_id => quest}}
        refute QuestLog.waiting_for_event?(log, h.event), h.name

        # (no public event the server runs has either number: one that did would not do the step)
        {after_event, _} =
          PlayerQuests.objective(%{quests: log, character: %{id: 1}}, 25, h.event)

        assert after_event.quests.quests[h.quest_id].objectives == progress, h.name
      end
    end
  end

  describe "Defend the Gate" do
    setup :zone

    test "accepting it starts three waves of four; the last one's death does the step", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      conn = connection()
      guid = hardy(zone, conn, id: id, position: @kit, character: [level: 14], health: 5_000_000)
      accept(zone, guid, @gate)
      stop_clock(zone, 3_000)

      # The window opens at once: initial delay, no wave yet (wave index -1: the client shows the whole 3:00).
      assert %{event: 85, mode: 2, wave: 0xFFFFFFFF} =
               status(await_packet(:server_path_soldier_holdout_status, @patience))

      for wave <- 0..2 do
        assert next_wave() == {85, wave}
        units = wave_units(zone, [@soldier, @cadet], 4)

        assert Enum.frequencies_by(units, & &1.entity.creature_id) == %{
                 @soldier => 2,
                 @cadet => 2
               }

        assert Enum.all?(
                 units,
                 &(distance(&1.entity.position, QuestHoldouts.get(@gate_step).position) < 45.0)
               )

        assert objectives(id, @gate) == [0], "wave #{wave}"
        kill(zone, units, guid)
      end

      assert ending() == {85, @success}

      assert eventually(fn -> objectives(id, @gate) == [1] end, @patience),
             inspect(objectives(id, @gate))

      assert script_errors(zone) == []
    end

    test "the next wave comes 10 s after a wave is dead, before the clock's 30 s", %{
      id: id,
      zone: zone
    } do
      scale_time(0.5)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      stop_clock(zone, 10_000)

      # Killed as soon as the zone has it: the pause is the plan's only while the clock's next wave is
      # further off than that.
      kill(zone, wave_units(zone, [@soldier, @cadet], 4), guid)
      assert next_wave() == {85, 0}

      # (5 s here; the clock's 15 s are held, so nothing else brings it, and the kill has 10 s before the clock's
      # next wave would shorten the pause)
      assert_action(zone, {:timer, :wave, 5_000}, @patience)
      assert next_wave() == {85, 1}
    end

    # Each event shows its own words in the window, the last one staying: "Holdout starting!" for a status,
    # "Incoming!" for a wave, which the recording shows at every wave.
    test "a wave is announced after the status that goes with it", %{id: id, zone: zone} do
      scale_time(0.1)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      _ = await_packet(:server_path_soldier_holdout_status, @patience)

      # Nobody kills the first wave, so the second comes by the clock.
      order =
        for _ <- 1..4 do
          assert_receive {:sent, opcode, _, _}
                         when opcode in [
                                :server_path_soldier_holdout_status,
                                :server_path_soldier_hold_out_next_wave
                              ],
                         @patience

          opcode
        end

      assert order == [
               :server_path_soldier_holdout_status,
               :server_path_soldier_hold_out_next_wave,
               :server_path_soldier_holdout_status,
               :server_path_soldier_hold_out_next_wave
             ]
    end

    test "standing at the marker without the quest, or with it done, starts nothing", %{
      id: id,
      zone: zone
    } do
      save(id, @gate, 2, [1])
      marker = QuestHoldouts.get(@gate_step).position
      enter(zone, connection(), id: id, position: marker, character: [level: 14])
      enter(zone, connection(), id: id + 1, position: marker, character: [level: 14])
      Process.sleep(3_500)
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}
      assert script(zone, "PathHoldout") == nil
    end

    test "a player who is still arriving at the place starts it when the arrival is over", %{
      id: id,
      zone: zone
    } do
      Application.put_env(:bezgelor_world, :arrival_grace_ms, 5_000)
      on_exit(fn -> Application.put_env(:bezgelor_world, :arrival_grace_ms, 0) end)
      save(id, @gate, 1, [0])
      before = System.monotonic_time(:millisecond)

      hardy(zone, connection(),
        id: id,
        position: QuestHoldouts.get(@gate_step).position,
        character: [level: 14, arriving: true],
        health: 5_000_000
      )

      _ = await_packet(:server_path_soldier_holdout_status, @patience)
      assert System.monotonic_time(:millisecond) - before >= 5_000
    end

    test "everybody dead ends it; a player who comes back to the place alive starts it again", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      marker = QuestHoldouts.get(@gate_step).position
      save(id, @gate, 1, [0])

      guid =
        hardy(zone, connection(),
          id: id,
          position: marker,
          character: [level: 14],
          health: 5_000_000
        )

      stop_clock(zone, 3_000)
      assert next_wave() == {85, 0}

      _ = wave_units(zone, [@soldier, @cadet], 4)
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {85, @fail_death}

      assert eventually(fn -> alive(zone, [@soldier, @cadet], marker) == [] end, @patience),
             "the wave left the field"

      assert objectives(id, @gate) == [0]
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      assert next_wave() == {85, 0}
    end

    test "the attackers follow a player who backs away inside the holdout", %{id: id, zone: zone} do
      scale_time(0.2)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      stop_clock(zone, 3_000)
      assert next_wave() == {85, 0}
      first = MapSet.new(wave_units(zone, [@soldier, @cadet], 4), & &1.entity.guid)
      Process.sleep(4_000)

      # From Kit (33 m from the marker) straight back to 47 m, past the default leash of 40 m.
      {mx, my, mz} = QuestHoldouts.get(@gate_step).position
      {kx, _, kz} = @kit

      for step <- 1..15 do
        part = 1 + step * 0.03
        Instance.player_moved(zone, guid, {mx + (kx - mx) * part, my, mz + (kz - mz) * part}, nil)
        Process.sleep(250)
      end

      Process.sleep(2_000)

      now = System.monotonic_time(:millisecond)

      wave =
        for id <- [@soldier, @cadet],
            c <- creatures_of(zone, id, {mx, my, mz}, 120.0),
            c.entity.guid in first,
            do: {c.ai.state, distance(CreatureCombat.current_position(c, now), {mx, my, mz})}

      # (at Kit they fight at 28 m from the marker)
      assert length(wave) == 4

      assert Enum.all?(wave, fn {state, from_marker} ->
               state == :combat and from_marker > 36.0
             end),
             inspect(wave)
    end

    test "leaving the place ends it for the player", %{id: id, zone: zone} do
      scale_time(0.2)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      _ = await_packet(:server_path_soldier_holdout_status, @patience)
      Instance.player_moved(zone, guid, @far_away, nil)
      assert ending() == {85, @fail_leave}
      assert objectives(id, @gate) == [0]
    end

    test "a script reload ends the run and leaves nothing of it behind", %{
      id: id,
      zone: {world, instance} = zone
    } do
      scale_time(0.2)
      marker = QuestHoldouts.get(@dusk_step).position
      save(id, @dusk, 1, [1, 0, 0])

      hardy(zone, connection(),
        id: id,
        position: marker,
        character: [level: 14],
        health: 5_000_000
      )

      assert next_wave() == {334, 0}
      # (a wave runs; how many of it are there by now depends on the machine)
      assert eventually(fn -> alive(zone, [@ghoul], marker) != [] end, @patience)
      assert [%{spawn_def: %{entity_type: 10}}] = creatures_of(zone, @ring, marker, 1.0)

      send(GenServer.whereis(Instance.via_tuple(world, instance)), :scripts_reloaded)
      assert ending() == {334, 8}

      assert eventually(
               fn ->
                 creatures_of(zone, @ring, marker, 10.0) == [] and
                   alive(zone, [@ghoul], marker) == []
               end,
               @patience
             )

      assert next_wave() == {334, 0}
    end

    test "a second player on the step joins the running holdout and shares it", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)

      first =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, first, @gate)
      # (not the check every 2 s, which takes the second in)
      stop_clock(zone, 3_000)
      assert next_wave() == {85, 0}

      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      save(other, @gate, 1, [0])
      marker = QuestHoldouts.get(@gate_step).position
      test = self()
      relay = spawn_link(fn -> relay(test) end)

      hardy(zone, connection(relay),
        id: other,
        position: marker,
        character: [level: 14],
        health: 5_000_000
      )

      assert_receive {:other, {:sent, :server_path_soldier_holdout_status, _, _}}, @patience

      for _ <- 0..2 do
        kill(zone, wave_units(zone, [@soldier, @cadet], 4), first)
      end

      assert eventually(
               fn -> objectives(id, @gate) == [1] and objectives(other, @gate) == [1] end,
               @patience
             )
    end
  end

  describe "a quest's run" do
    setup :zone

    test "nobody kills the wave: the time runs out and the step stays open", %{id: id, zone: zone} do
      scale_time(0.02)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      assert ending() == {85, @fail_time}
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
      assert objectives(id, @gate) == [0]
    end

    test "the waves come in at the marker and the Defender's line goes out; after a win the bodies stay",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      marker = QuestHoldouts.get(@gate_step).position

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      stop_clock(zone, 3_000)
      assert [_defender] = creatures_of(zone, 19_819, marker, 10.0)

      assert eventually(
               fn ->
                 match?(
                   [%{spawn_def: %{entity_type: 10}}],
                   creatures_of(zone, @ring, marker, 1.0)
                 )
               end,
               @patience
             ),
             "the ring lies at the marker while the holdout runs"

      assert_action(zone, {:say, {:creature_id, 19_819}, {:text_id, 171_106}}, @patience)

      for _ <- 0..2 do
        units = wave_units(zone, [@soldier, @cadet], 4)
        assert Enum.all?(units, &(distance(&1.spawn_position, marker) < 3.5))
        kill(zone, units, guid)
      end

      assert ending() == {85, @success}
      assert eventually(fn -> creatures_of(zone, @ring, marker, 10.0) == [] end, @patience)

      assert Enum.sum(
               for c <- [@soldier, @cadet], do: length(creatures_of(zone, c, marker, 70.0))
             ) >= 4
    end

    # They went for the nearest player of the whole zone, on the quest or not.
    test "the attackers come for who takes part, not for somebody nearer to where they come in",
         %{
           id: id,
           zone: zone
         } do
      marker = QuestHoldouts.get(@gate_step).position
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)

      hardy(zone, connection(),
        id: other,
        position: marker,
        character: [level: 14],
        health: 5_000_000
      )

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      assert next_wave() == {85, 0}
      assert targets(wave_units(zone, [@soldier, @cadet], 4)) == [guid]
    end

    test "attackers whose player died come for another who takes part", %{id: id, zone: zone} do
      scale_time(0.5)
      {guid, second} = two_on_the_step(zone, id)
      assert next_wave() == {85, 0}
      assert targets(wave_units(zone, [@soldier, @cadet], 4)) == [second]
      assert {:ok, :killed} = Instance.death_admin(zone, second, :kill)

      # (the next wave's attackers would send these too)
      stop_clock(zone, 3_000)
      marker = QuestHoldouts.get(@gate_step).position

      assert eventually(
               fn -> targets(alive(zone, [@soldier, @cadet], marker)) == [guid] end,
               @patience
             )
    end

    test "a stealthed player is passed over for one the attackers can see", %{id: id, zone: zone} do
      {guid, second} = two_on_the_step(zone, id)

      Instance.cast_spell(zone, second, %{
        spell4_id: 46_073,
        target_id: second,
        user_initiated: false
      })

      _ = await_packet(:server_unit_stealth, @patience)
      assert next_wave() == {85, 0}
      assert targets(wave_units(zone, [@soldier, @cadet], 4)) == [guid]
    end

    # The zone's own aggro starts no fight with a player under an AggroImmune aura (GitHub #1989);
    # the attackers are not sent at one either, and are once it has ended.
    test "a player no creature may start a fight with is sent the attackers once that ends", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      # "Q4508 - Aggro Immune - Cinematic": one AggroImmune row of 10 s.
      Instance.cast_spell(zone, guid, %{spell4_id: 28_899, target_id: guid, user_initiated: false})

      assert eventually(fn -> aggro_immune?(zone, guid) end, @patience)
      accept(zone, guid, @gate)
      stop_clock(zone, 3_000)
      _ = wave_units(zone, [@soldier, @cadet], 4)

      # From one look at the zone, as soon as it has the wave (and not after the packets the client's parser checks):
      # the attackers' targets while the aura still lasts.
      assert {true, [nil]} = immune_and_targets(zone, guid),
             "the aura ended before the wave was counted, or an attacker was sent at the player"

      assert next_wave() == {85, 0}

      marker = QuestHoldouts.get(@gate_step).position

      assert eventually(
               fn -> targets(alive(zone, [@soldier, @cadet], marker)) == [guid] end,
               @patience
             )
    end

    test "a player who drops the quest is out of it", %{id: id, zone: zone} do
      scale_time(0.2)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      assert next_wave() == {85, 0}
      Instance.quest_abandon(zone, guid, @gate)
      assert ending() == {85, @fail_leave}
    end

    test "with nobody alive at the place a lost one does not start again", %{id: id, zone: zone} do
      scale_time(0.05)
      marker = QuestHoldouts.get(@gate_step).position
      save(id, @gate, 1, [0])

      guid =
        hardy(zone, connection(),
          id: id,
          position: marker,
          character: [level: 14],
          health: 5_000_000
        )

      stop_clock(zone)
      assert next_wave() == {85, 0}
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {85, @fail_death}
      Process.sleep(3_000)
      assert script(zone, "PathHoldout") == nil
    end

    test "a player on the step starts it within 20 m of the place", %{id: id, zone: zone} do
      scale_time(0.05)
      save(id, @gate, 1, [0])
      {x, y, z} = QuestHoldouts.get(@gate_step).position

      guid =
        hardy(zone, connection(),
          id: id,
          position: {x + 22.0, y, z},
          character: [level: 14],
          health: 5_000_000
        )

      Process.sleep(3_000)
      assert script(zone, "PathHoldout") == nil
      Instance.player_moved(zone, guid, {x + 18.0, y, z}, nil)
      assert next_wave() == {85, 0}
    end

    test "a lost Ravenous Dusk starts again without using the charge again", %{id: id, zone: zone} do
      scale_time(0.2)
      save(id, @dusk, 1, [1, 0, 0])
      place = QuestHoldouts.get(@dusk_step).position

      guid =
        hardy(zone, connection(),
          id: id,
          position: place,
          character: [level: 14],
          health: 5_000_000
        )

      assert next_wave() == {334, 0}
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {334, @fail_death}
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      assert next_wave() == {334, 0}
    end
  end

  describe "Ravenous Dusk" do
    setup :zone

    test "arming the charge starts it: four ghouls, two ghouls and a wight, then the malignant",
         %{id: id, zone: zone} do
      scale_time(0.2)
      save(id, @dusk, 1, [0, 0, 0])

      guid =
        hardy(zone, connection(),
          id: id,
          position: @at_charge,
          character: [level: 14],
          health: 5_000_000
        )

      # Walking up to the charge did the step before (reports 1197, 2170).
      Instance.player_moved(zone, guid, QuestHoldouts.get(@dusk_step).position, nil)
      Process.sleep(3_000)
      assert objectives(id, @dusk) == [0, 0, 0]
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}

      [charge] = creatures_of(zone, @charge, @at_charge, 15.0)
      Instance.activate_unit(zone, guid, charge.entity.guid)
      stop_clock(zone, 3_000)

      for {wave, expected} <- [
            {0, %{@ghoul => 4}},
            {1, %{@ghoul => 2, @wight => 1}},
            {2, %{@malignant => 1}}
          ] do
        assert next_wave() == {334, wave}

        units =
          wave_units(zone, [@ghoul, @wight, @malignant], expected |> Map.values() |> Enum.sum())

        assert Enum.frequencies_by(units, & &1.entity.creature_id) == expected
        assert Enum.at(objectives(id, @dusk), 1) == 0

        # On the floor the marker stands on: the terrain is 6.7 m under it here (BezgelorData.Terrain).
        {_, floor, _} = QuestHoldouts.get(@dusk_step).position
        assert Enum.all?(units, &(abs(elem(&1.spawn_position, 1) - floor) < 0.5))
        kill(zone, units, guid)
      end

      assert ending() == {334, @success}

      assert eventually(fn -> match?([1, 1 | _], objectives(id, @dusk)) end, @patience),
             inspect(objectives(id, @dusk))

      assert script_errors(zone) == []
    end
  end

  describe "Gallow's Departed" do
    setup :zone

    # The recording (Menelamdir, part 9, from 31:30) starts it by talking to Chronicler Holt. The marker, at the coffin
    # 6 m from him, did the step (reports 1738, 2218).
    test "standing at the coffin neither does the step nor starts it; talking to Holt does, and three waves come",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      guid = mourner(zone, id)
      Process.sleep(3_000)
      assert objectives(id, @memorial) == [0]
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}

      talk_to_holt(zone, guid)
      stop_clock(zone, 3_000)

      assert %{event: 92, mode: 2, wave: 0xFFFFFFFF} =
               status(await_packet(:server_path_soldier_holdout_status, @patience))

      for {index, expected} <- [
            {1, %{@carver => 2, @pounder => 1}},
            {2, %{@gunner => 1, @carver => 2}},
            {3, %{@breaker => 1, @carver => 2}}
          ] do
        # (the event's waves are numbered 1, 2, 3: the client counts the numbers up to the one sent, 0x140616cf0)
        assert next_wave() == {92, index}
        units = throgs(zone, 3)
        assert Enum.frequencies_by(units, & &1.entity.creature_id) == expected
        assert objectives(id, @memorial) == [0], "wave #{index}"
        kill(zone, units, guid)
      end

      assert ending() == {92, @success}
      assert eventually(fn -> objectives(id, @memorial) == [1] end, @patience)
      assert script_errors(zone) == []
    end

    test "the attackers run in from far off, each wave from three of the same four points", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      guid = mourner(zone, id)
      talk_to_holt(zone, guid)

      # (and the area check every 2 s: the attackers are sent when they come in, the third wave's too)
      stop_clock(zone, 1_500)
      {mx, _, mz} = QuestHoldouts.get(@memorial_step).position

      for expected <- [
            [{@carver, :north}, {@carver, :south}, {@pounder, :southeast}],
            [{@gunner, :north}, {@carver, :south}, {@carver, :southwest}],
            [{@breaker, :north}, {@carver, :south}, {@carver, :southeast}]
          ] do
        _ = next_wave()
        units = throgs(zone, 3)
        assert targets(units) == [guid]

        from =
          for u <- units, {x, _, z} = u.spawn_position do
            assert :math.sqrt((x - mx) ** 2 + (z - mz) ** 2) > 25.0

            side =
              cond do
                z < mz - 25 -> :north
                z > mz + 25 -> :south
                x > mx -> :southeast
                true -> :southwest
              end

            {u.entity.creature_id, side}
          end

        assert Enum.sort(from) == Enum.sort(expected)
        kill(zone, units, guid)
      end
    end

    # A player on the step can stand up to 80 m from the coffin, and the points are up to 39 m from it: the south
    # attacker of the first wave reaches a player 55 m north of the coffin and does not turn back on the way.
    test "an attacker from a far point reaches a player on the far side of the coffin", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      guid = mourner(zone, id)
      talk_to_holt(zone, guid)
      stop_clock(zone, 3_000)
      {cx, cy, cz} = coffin()
      far = {cx, BezgelorData.Terrain.height_at(51, cx, cz - 55.0) || cy, cz - 55.0}
      Instance.player_moved(zone, guid, far, nil)
      assert next_wave() == {92, 1}
      [south] = for c <- throgs(zone, 3), elem(c.spawn_position, 2) > cz + 25.0, do: c

      reached =
        eventually(
          fn ->
            [c] =
              for c <- creatures_of(zone, @carver, far, 200.0),
                  c.entity.guid == south.entity.guid,
                  do: c

            send(self(), {:carver, c.ai.state})
            now = System.monotonic_time(:millisecond)
            distance(CreatureCombat.current_position(c, now), far) <= 8.0
          end,
          @patience
        )

      states = Enum.dedup(collect_states([]))
      assert reached, inspect(states)
      refute :evade in states, inspect(states)
    end

    test "the last wave's attackers come 5 s after it is announced, and it is not won before they are dead",
         %{
           id: id,
           zone: zone
         } do
      assert Holdout.wave_delay_ms(QuestHoldouts.get(@memorial_step), 2) == 5_000
      scale_time(0.2)
      guid = mourner(zone, id)
      talk_to_holt(zone, guid)
      assert next_wave() == {92, 1}
      kill(zone, throgs(zone, 3), guid)
      assert next_wave() == {92, 2}
      left = throgs(zone, 3)
      # The second wave outlives the clock's 40 s (8 s here) and dies once the third is announced.
      assert next_wave() == {92, 3}
      kill(zone, left, guid)
      refute_receive {:sent, :server_path_soldier_holdout_end, _, _}, 500
      units = throgs(zone, 3)
      log = Instance.scripts(zone, :log)

      announced =
        Enum.find(
          log,
          &match?({:packet, _, %ServerPathSoldierHoldOutNextWave{wave_index: 3}}, &1.action)
        )

      came = Enum.find(log, &match?({:spawn, @breaker, _, _}, &1.action))
      # (1 s here: the zone was told to wait that long, and a busy one can be later with it)
      assert_action(zone, {:timer, :attackers, 1_000, _})
      assert came.at - announced.at >= 950
      kill(zone, units, guid)
      assert ending() == {92, @success}
    end

    test "Holt speaks to a player who comes up, the mourners cry out, and Holt goes on after the victory",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      guid = mourner(zone, id)
      assert_action(zone, {:say, {:creature_id, @holt}, {:text_id, 184_251}}, @patience)
      assert_action(zone, {:say, {:creature_id, @holt}, {:text_id, 194_356}}, @patience)
      refute said?(zone, 174_737)

      talk_to_holt(zone, guid)
      stop_clock(zone, 3_000)
      # (a bubble only: the recording's chat does not have them)
      assert eventually(fn -> cried?(zone, 174_760) end, @patience)
      assert eventually(fn -> cried?(zone, 174_761) end, @patience)
      assert eventually(fn -> cried?(zone, 174_762) end, @patience)

      for _ <- 1..3 do
        _ = next_wave()
        kill(zone, throgs(zone, 3), guid)
      end

      assert ending() == {92, @success}
      assert eventually(fn -> cried?(zone, 193_028) end, @patience)
      assert_action(zone, {:say, {:creature_id, @holt}, {:text_id, 174_737}}, @patience)
      assert_action(zone, {:say, {:creature_id, @holt}, {:text_id, 193_103}}, @patience)
    end

    test "Holt has nothing to say to a player without the step, nor while it is fought", %{
      id: id,
      zone: zone
    } do
      scale_time(0.05)
      save(id, @memorial, 2, [1])

      hardy(zone, connection(),
        id: id,
        position: coffin(),
        character: [level: 10],
        health: 5_000_000
      )

      Process.sleep(2_500)
      refute said?(zone, 184_251)

      first = id + 1
      on_exit(fn -> MemoryStore.reset(first) end)
      guid = mourner(zone, first, {4051.0, -1054.0, -3890.0})
      talk_to_holt(zone, guid)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
      # (its time limit is 9 s here, and a slow machine can need as long to get this far)
      hold_timers(zone, run.id)
      Instance.player_moved(zone, guid, coffin(), nil)
      assert eventually(fn -> noticed(zone) == [guid] end, @patience)
      Process.sleep(500)
      assert script(zone, "PathHoldout")
      refute said?(zone, 184_251)
    end

    test "a player who comes up while it is fought is not greeted once it is over", %{
      id: id,
      zone: zone
    } do
      scale_time(0.5)
      guid = mourner(zone, id, {4051.0, -1054.0, -3890.0})
      talk_to_holt(zone, guid)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
      Instance.player_moved(zone, guid, coffin(), nil)
      assert eventually(fn -> noticed(zone) == [guid] end, @patience)
      Instance.scripts(zone, {:trigger, run.id, :on_signal, [:cancel, nil]})
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
      # (the second line of a greeting is due 2.1 s after it)
      Process.sleep(2_600)
      refute said?(zone, 184_251)
      refute said?(zone, 194_356)
    end

    test "a greeting stops when the holdout starts", %{id: id, zone: zone} do
      guid = mourner(zone, id)
      assert_action(zone, {:say, {:creature_id, @holt}, {:text_id, 184_251}}, @patience)
      talk_to_holt(zone, guid)
      assert eventually(fn -> script(zone, "PathHoldout") end, @patience)
      # (its second line is due 4.25 s after the first)
      Process.sleep(4_600)
      assert script(zone, "PathHoldout")
      refute said?(zone, 194_356)
    end

    test "Holt greets once when players come up one after another", %{id: id, zone: zone} do
      first = mourner(zone, id)
      assert_action(zone, {:say, {:creature_id, @holt}, {:text_id, 184_251}}, @patience)
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      second = mourner(zone, other)

      assert eventually(
               fn -> Enum.sort(noticed(zone)) == Enum.sort([first, second]) end,
               @patience
             )

      Process.sleep(300)
      assert Enum.count(actions(zone), &match?({_, {:say, _, {_, 184_251}}}, &1)) == 1
    end

    # The town's bank (a Personal Depositron at this place) is 22 m from where the northern attacker comes in, the
    # coffin 33 m.
    test "the attackers come for who takes part, not for somebody nearer to where they come in",
         %{id: id, zone: zone} do
      guid = mourner(zone, id)
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)

      hardy(zone, connection(),
        id: other,
        position: {4068.3, -1051.8, -3949.5},
        character: [level: 10],
        health: 5_000_000
      )

      talk_to_holt(zone, guid)
      assert next_wave() == {92, 1}
      assert for(c <- throgs(zone, 3), uniq: true, do: c.ai.target_guid) == [guid]
    end

    # The client never plays the mourners' own cower (Creature2 animation 5555): its prerequisite, type 126, is always
    # false there (0x1404a3dae -> 0x140001ba0), and an emote does not show over the animation four of them have instead.
    # The recording's mourners do not cower before the fight.
    test "the mourners cower and weep from the first wave on, and stand up one after another once it is over",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      guid = mourner(zone, id)
      assert cowering(zone) == []
      talk_to_holt(zone, guid)
      stop_clock(zone, 3_000)
      assert next_wave() == {92, 1}
      assert eventually(fn -> cowering(zone) == @citizens end, @patience)
      # (nobody before the wave is announced)
      log = actions(zone)

      announced =
        Enum.find_index(log, &match?({_, {:packet, _, %ServerPathSoldierHoldOutNextWave{}}}, &1))

      first = Enum.find_index(log, &match?({_, {:apply_aura, {:creature_id, _}, _}}, &1))
      assert announced < first
      assert eventually(fn -> posed(zone) == @citizens end, @patience)
      kill(zone, throgs(zone, 3), guid)

      for _ <- 2..3 do
        _ = next_wave()
        kill(zone, throgs(zone, 3), guid)
      end

      assert risen(zone) == []
      assert ending() == {92, @success}
      assert eventually(fn -> Enum.sort(risen(zone)) == @citizens end, @patience)
      assert List.last(risen(zone)) == 17_753
      assert eventually(fn -> posed(zone) == [] end, @patience)
      assert script_errors(zone) == []
    end

    test "Holt cannot be used while it runs, and can again once it is lost", %{id: id, zone: zone} do
      scale_time(0.05)
      guid = mourner(zone, id)
      [holt] = creatures_of(zone, @holt, coffin(), 15.0)
      talk_to_holt(zone, guid)
      stop_clock(zone)
      assert in_use() == {holt.entity.guid, 1}
      assert next_wave() == {92, 1}
      assert eventually(fn -> posed(zone) == @citizens end, @patience)
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert in_use() == {holt.entity.guid, 0}
      # (the mourners stand up after a defeat too)
      assert eventually(fn -> posed(zone) == [] end, @patience)
    end

    test "Holt is in use for a player who joins, and free for one who goes away", %{
      id: id,
      zone: zone
    } do
      guid = mourner(zone, id)
      [holt] = creatures_of(zone, @holt, coffin(), 15.0)
      talk_to_holt(zone, guid)
      assert in_use() == {holt.entity.guid, 1}
      test = self()
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      relay = spawn_link(fn -> relay(test) end)
      second = mourner(zone, other, coffin(), connection(relay))
      assert_receive {:other, {:sent, :server_unit_in_use, joined, _}}, @patience
      assert in_use_of(joined) == {holt.entity.guid, 1}
      Instance.player_moved(zone, second, {4051.0, -1054.0, -3820.0}, nil)
      assert_receive {:other, {:sent, :server_unit_in_use, away, _}}, @patience
      assert in_use_of(away) == {holt.entity.guid, 0}
    end

    test "a lost one waits for Holt to be talked to again", %{id: id, zone: zone} do
      scale_time(0.05)
      guid = mourner(zone, id)
      talk_to_holt(zone, guid)
      stop_clock(zone)
      assert next_wave() == {92, 1}
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {92, @fail_death}
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      refute_receive {:sent, :server_path_soldier_hold_out_next_wave, _, _}, 3_500
      # (nobody thanks for a defence that was lost)
      refute said?(zone, 174_737)
      talk_to_holt(zone, guid)
      assert next_wave() == {92, 1}
    end
  end

  describe "Trial of Strength" do
    @describetag world: 22
    setup :zone

    # The captures were taken during a trial: three Aspirants, a Petitioner and the ring stood there for good.
    test "nobody stands in the arena before it, and neither the accept nor the arena does the step",
         %{
           id: id,
           zone: zone
         } do
      guid = challenger(zone, id, [])
      accept(zone, guid, @trial)
      # (a marker counts when who stands in it moves)
      {x, y, z} = arena()
      Instance.player_moved(zone, guid, {x + 5.0, y, z}, nil)
      Process.sleep(3_000)
      assert objectives(id, @trial) == [0]
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}

      for unit <- [@aspirant, @petitioner, @ring],
          do: assert(creatures_of(zone, unit, arena(), 60.0) == [])

      assert [_sword] = creatures_of(zone, @sword, arena(), 5.0)
    end

    test "Varonia's hologram is there for who took the quest, on its table, and speaks at the accept",
         %{
           id: id,
           zone: zone
         } do
      guid = challenger(zone, id, [])
      [varonia] = creatures_of(zone, @varonia, arena(), 60.0)
      # (a captured Platform unit: the zone left it out, and she stood in the air)
      assert [%{spawn_def: %{keep_height: true, plain: true}} = table] =
               creatures_of(zone, @holotable, varonia.entity.position, 2.0)

      assert sees?(zone, guid, table)
      refute sees?(zone, guid, varonia)
      accept(zone, guid, @trial)
      assert eventually(fn -> sees?(zone, guid, varonia) end, @patience)
      assert_action(zone, {:say, {:creature_id, @varonia}, {:text_id, 443_784}}, @patience)
    end

    test "the sword starts it; one, two and two Aspirants and a Petitioner give up, and nobody dies",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      guid = challenger(zone, id)
      grasp(zone, guid)
      stop_clock(zone, 3_000)

      left =
        for {wave, creature, count} <- [
              {0, @aspirant, 1},
              {1, @aspirant, 2},
              {2, @aspirant, 2},
              {3, @petitioner, 1}
            ] do
          assert next_wave() == {247, wave}
          units = for(c <- fighters(zone, count), do: c.entity)
          assert Enum.all?(units, &(&1.creature_id == creature))
          assert objectives(id, @trial) == [0]

          # (a hit far beyond its health)
          for %{guid: unit} <- units do
            assert {:ok, :damaged, %{remaining_health: 1}} = damage(zone, unit, guid, 10_000_000)
            unit
          end
        end

      [petitioner] = List.last(left)
      assert ending() == {247, @success}
      assert eventually(fn -> objectives(id, @trial) == [1] end, @patience)

      for unit <- [@aspirant, @petitioner, @ring],
          do: assert(creatures_of(zone, unit, arena(), 80.0) == [])

      # The last one left at the end of its own scene: the end of the run found nobody to take away.
      assert Enum.any?(actions(zone), &match?({"PathHoldout", {:despawn, ^petitioner}}, &1))
      assert script_errors(zone) == []
    end

    test "one that gives up leaves the fight, says so, is friendly and whole again, and walks out",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.5)
      guid = challenger(zone, id)
      grasp(zone, guid)
      far_away(zone, id + 1)
      [%{entity: %{guid: unit, max_health: max}}] = fighters(zone, 1)
      # (the steps up to the walk come sooner; the rest is brought by hand)
      stop_clock(zone, 1_500)
      assert eventually(fn -> creature(zone, unit).ai.state == :combat end, @patience)

      quarter = ceil(max / 4)

      assert {:ok, :damaged, _} =
               damage(zone, unit, guid, creature(zone, unit).entity.health - quarter)

      assert creature(zone, unit).ai.state == :combat
      assert {:ok, :damaged, _} = damage(zone, unit, guid, 1 + quarter - floor(max / 4))
      assert %{ai: %{state: :idle, threat_table: threat}} = creature(zone, unit)
      assert threat == %{}
      assert {:error, :invulnerable} = damage(zone, unit, guid, 100)

      assert_action(zone, {:visual_effect, ^unit, 33_461, _}, @patience)
      assert_action(zone, {:say, ^unit, "I yield! I yield!"}, @patience)
      # The kneeling goes to who is near, not to the whole of Wilderrun.
      assert_receive {:sent, :server_cinematic_visual_effect_add, _, :ok}, @patience
      refute_receive {:other, {:sent, :server_cinematic_visual_effect_add, _, _}}, 500

      assert eventually(
               fn ->
                 match?(%{entity: %{health: ^max}}, creature(zone, unit)) and
                   Faction.client_disposition(166, creature(zone, unit).entity.faction) ==
                     :friendly
               end,
               @patience
             )

      assert eventually(
               fn -> match?(%{move: %{to: {1304.6, _, -1848.9}}}, creature(zone, unit)) end,
               @patience
             )

      assert_action(zone, {:move_to, ^unit, _, 3.0}, @patience)
      # The run sends its attackers out every 2 s: not one that gave up.
      trigger(zone, "PathHoldout", :on_timer, [:area, nil])
      assert creature(zone, unit).ai.state == :idle
      trigger(zone, "PathHoldout", :on_timer, [{:yield, :gone, unit}, 370_825])
      assert eventually(fn -> creature(zone, unit) == nil end, @patience)
      assert objectives(id, @trial) == [0]
    end

    # Creature2ActionText 501, the row of both, which the extracted tables do not have.
    test "what the attackers shout, and how often, is the client's" do
      assert for(c <- QuestHoldouts.get(@trial_step).cries, do: {c.on, c.creature_ids, c.chance, c.text_ids, c.distinct}) == [
               {:fight, [@aspirant, @petitioner], 100, [375_186, 375_187, 375_188, 375_189], true},
               {:kill, [@aspirant, @petitioner], 75, [375_190, 375_191, 375_192, 375_193], false}
             ]
    end

    test "each attacker shouts once as it comes, in a bubble, also when it lives to see later waves", %{id: id, zone: zone} do
      scale_time(0.2)
      guid = challenger(zone, id)
      grasp(zone, guid)
      stop_clock(zone, 3_000)
      first = for c <- fighters(zone, 1), do: c.entity.guid
      assert eventually(fn -> length(shouts(zone, first, :fight)) == 1 end, @patience)

      trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
      units = for c <- fighters(zone, 3), do: c.entity.guid
      assert eventually(fn -> length(shouts(zone, units, :fight)) == 3 end, @patience)

      # (who has had its turn gets no second one)
      trigger(zone, "PathHoldout", :on_timer, [:cries, nil])
      assert Enum.sort(for {unit, _} <- shouts(zone, units, :fight), do: unit) == Enum.sort(units)
      assert shouts(zone, units, :kill) == []
    end

    # Nine attackers and eight texts: each text is heard, and the ninth attacker says one again.
    test "the attackers of a wave shout different texts while there are any left", %{id: id, zone: zone} do
      texts = Enum.to_list(375_186..375_193)

      change_trial(fn %{waves: [first | others], cries: [fight | kill]} = h ->
        first = %{first | spawns: [{@aspirant, 9}], from: List.duplicate(hd(first.from), 9)}
        %{h | waves: [first | others], cries: [%{fight | text_ids: texts} | kill]}
      end)

      scale_time(0.2)
      guid = challenger(zone, id)
      grasp(zone, guid)
      stop_clock(zone, 3_000)
      units = for c <- fighters(zone, 9), do: c.entity.guid
      assert eventually(fn -> length(shouts(zone, units, :fight)) == 9 end, @patience)
      said = shouts(zone, units, :fight)
      assert Enum.sort(for {unit, _} <- said, do: unit) == Enum.sort(units)
      assert Enum.sort(Enum.uniq(for {_, text} <- said, do: text)) == texts
    end

    test "who kills a player says so", %{id: id, zone: zone} do
      # (sure to say so, and sure to say nothing as it comes)
      change_trial(fn h -> %{h | cries: for(c <- h.cries, do: %{c | chance: if(c.on == :kill, do: 100, else: 0)})} end)
      scale_time(0.2)
      guid = challenger(zone, id)
      grasp(zone, guid)
      stop_clock(zone, 3_000)
      [%{entity: %{guid: unit}}] = fighters(zone, 1)
      # (its health goes to 1: the next blow is the last)
      BezgelorWorld.GodMode.set(guid, false)
      :ok = Instance.update_entity(zone, guid, &%{&1 | health: 1})
      assert eventually(fn -> match?([{^unit, _}], shouts(zone, [unit], :kill)) end, @patience)
      assert shouts(zone, [unit], :fight) == []
      assert ending() == {247, @fail_death}
    end
  end

  # -- helpers -------------------------------------------------------------------------------------

  # What those of `guids` shouted of the trial's texts for a moment (`cries`): `{guid, text}`, in order.
  defp shouts(zone, guids, on) do
    texts = for %{on: ^on} = c <- QuestHoldouts.get(@trial_step).cries, t <- c.text_ids, do: t
    for {_, {:say, guid, {:line, text}}} <- actions(zone), guid in guids, text in texts, do: {guid, text}
  end

  # The trial's plan changed for one test.
  defp change_trial(change) do
    plan = change.(QuestHoldouts.get(@trial_step))
    key = {QuestHoldouts, :index}
    index = :persistent_term.get(key)
    on_exit(fn -> :persistent_term.put(key, index) end)

    :persistent_term.put(key, %{
      all: [plan | Enum.reject(index.all, &(&1.objective_id == @trial_step))],
      by_objective: Map.put(index.by_objective, @trial_step, plan)
    })

    plan
  end

  # Two players on "Defend the Gate": one beside Kit, 33 m from the marker, and a Stalker at the marker, who starts it.
  defp two_on_the_step(zone, id) do
    other = id + 1
    on_exit(fn -> MemoryStore.reset(other) end)
    for i <- [id, other], do: save(i, @gate, 1, [0])

    guid =
      hardy(zone, connection(), id: id, position: @kit, character: [level: 14], health: 5_000_000)

    marker = QuestHoldouts.get(@gate_step).position
    stalker = [level: 14, class: 5]

    {guid,
     hardy(zone, connection(), id: other, position: marker, character: stalker, health: 5_000_000)}
  end

  # `ScriptCase.enter/3`'s `health:` gives way to the character's own on entry (2,800 at level 14), and a player who
  # stands in a wave dies in about 16 s: the zone is given the health after the entry.
  defp hardy(zone, conn, opts) do
    guid = enter(zone, conn, opts)
    health = Keyword.fetch!(opts, :health)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: health, max_health: health})
    guid
  end

  defp targets(units), do: for(c <- units, uniq: true, do: c.ai.target_guid)

  defp aggro_immune?({world, instance}, guid) do
    state = GenServer.call(Instance.via_tuple(world, instance), :get_state)
    BezgelorWorld.Zone.PlayerAuras.aggro_immune?(state.player_info[guid])
  end

  # Whether the player is immune to aggro, and the targets of the Gate's living attackers, from one
  # look at the zone.
  defp immune_and_targets({world, instance}, guid) do
    state = GenServer.call(Instance.via_tuple(world, instance), :get_state)
    marker = QuestHoldouts.get(@gate_step).position

    targets =
      for c <- Map.values(state.zone_creatures.creatures),
          c.entity.creature_id in [@soldier, @cadet],
          c.entity.health > 0,
          distance(c.entity.position, marker) < 70.0,
          uniq: true,
          do: c.ai.target_guid

    {BezgelorWorld.Zone.PlayerAuras.aggro_immune?(state.player_info[guid]), targets}
  end

  defp arena, do: QuestHoldouts.get(@trial_step).position

  # A player in the arena, on the step unless `progress` is empty.
  # A player 400 m from the arena, whose packets come as `{:other, packet}`.
  defp far_away(zone, id) do
    on_exit(fn -> MemoryStore.reset(id) end)
    test = self()
    relay = spawn_link(fn -> relay(test) end)
    {x, y, z} = arena()
    character = [level: 37, faction_id: 166, race: 5]
    enter(zone, connection(relay), id: id, position: {x + 400.0, y, z}, character: character)
  end

  defp challenger(zone, id, progress \\ [0]) do
    if progress != [], do: save(id, @trial, 1, progress)
    character = [level: 37, faction_id: 166, race: 5]

    guid =
      hardy(zone, connection(),
        id: id,
        position: arena(),
        character: character,
        health: 5_000_000
      )

    # (its attackers fight for as long as a slow machine takes)
    BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp sees?(zone, guid, unit),
    do: not MapSet.member?(Instance.hidden_units(zone, guid), unit.entity.guid)

  defp grasp(zone, guid) do
    [sword] = creatures_of(zone, @sword, arena(), 5.0)
    Instance.activate_unit(zone, guid, sword.entity.guid)
  end

  # The trial's attackers who have not given up, once all `count` are there.
  defp fighters(zone, count) do
    fighting = fn ->
      for c <- alive(zone, [@aspirant, @petitioner], arena()),
          not match?(%{script_flags: %{yielded: true}}, c),
          do: c
    end

    assert eventually(fn -> length(fighting.()) == count end, @patience),
           "#{length(fighting.())} of #{count}"

    fighting.()
  end

  defp creature(zone, guid),
    do:
      Enum.find(
        Instance.creatures_in_range(zone, arena(), 100.0, true),
        &(&1.entity.guid == guid)
      )

  defp coffin, do: QuestHoldouts.get(@memorial_step).position

  defp collect_states(acc) do
    receive do
      {:carver, state} -> collect_states([state | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  # Who `QuestHoldouts` saw at the memorial at its last check.
  defp noticed(zone), do: Map.get(script_state(zone, "QuestHoldouts").near, @memorial_step, [])

  defp mourner(zone, id, position \\ nil, conn \\ connection()) do
    save(id, @memorial, 1, [0])

    hardy(zone, conn,
      id: id,
      position: position || coffin(),
      character: [level: 10],
      health: 5_000_000
    )
  end

  defp talk_to_holt(zone, guid) do
    [holt] = creatures_of(zone, @holt, coffin(), 15.0)
    Instance.activate_unit(zone, guid, holt.entity.guid)
  end

  # The living attackers of the memorial, once all `count` are there.
  defp throgs(zone, count) do
    ids = [@carver, @pounder, @breaker, @gunner]

    assert eventually(fn -> length(alive(zone, ids, coffin())) == count end, @patience),
           "#{length(alive(zone, ids, coffin()))} of #{count}"

    alive(zone, ids, coffin())
  end

  # The people given a pose spell, and those it was taken off again, in that order.
  defp cowering(zone),
    do:
      Enum.sort(
        for {_, {:apply_aura, {:creature_id, who}, _spell}} <- actions(zone), uniq: true, do: who
      )

  # The mourners who have a pose's aura.
  defp posed(zone) do
    poses = for {who, spell, _ms} <- QuestHoldouts.get(@memorial_step).poses, do: {who, spell}

    Enum.sort(
      for {who, spell} <- poses,
          c <- creatures_of(zone, who, coffin(), 15.0),
          Enum.any?(Map.get(c, :auras, %{}), fn {_, aura} -> aura.spell4_id == spell end),
          do: who
    )
  end

  defp risen(zone),
    do:
      for(
        {_, {:remove_aura, {:creature_id, who}, _, :any}} <- actions(zone),
        uniq: true,
        do: who
      )

  defp in_use(timeout \\ @patience), do: in_use_of(await_packet(:server_unit_in_use, timeout))

  defp in_use_of(data) do
    r = PacketReader.new(data)
    {:ok, unit, r} = PacketReader.read_bits(r, 32)
    {:ok, in_use, _} = PacketReader.read_bits(r, 1)
    {unit, in_use}
  end

  defp said?(zone, text_id),
    do: Enum.any?(actions(zone), fn {_, action} -> match?({:say, _, {_, ^text_id}}, action) end)

  # A mourner's speech bubble.
  defp cried?(zone, text_id) do
    Enum.any?(actions(zone), fn
      {_, {:say, {:creature_id, who}, {:line, ^text_id}}} -> who in @citizens
      _ -> false
    end)
  end

  defp zone(context) do
    world = context[:world] || 51
    id = 83_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    # The map scripts of the world as production binds them.
    scripts = for {module, args} <- Registry.lookup(:map, world), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: world,
        instance_id: 870_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, id: id, zone: zone}
  end

  defp scale_time(scale) do
    Application.put_env(:bezgelor_world, :holdout_time_scale, scale)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
  end

  # A holdout at a twentieth of its time sends the next wave 1.5 s after the last and is over in 9 s, sooner than a busy
  # machine gets to kill a wave. From here on the run starts no timer of `min_ms` or more. The hold cancels the running
  # ones that still have `min_ms` left and keeps the others, so it has to come before the clock's timer runs below
  # `min_ms`: the tests that kill waves run at a fifth of the time and hold the timers of 3 s or more, which gives it
  # about 4.6 s after the run starts (the clock's next wave comes 6 s after the first, 7 s in Ravenous Dusk). The test of
  # the pause after a cleared wave runs at a half and holds those of 10 s or more (9.25 s).
  defp stop_clock(zone, min_ms \\ 1_000) do
    run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
    assert run, "no holdout runs"
    hold_timers(zone, run.id, min_ms)
  end

  defp save(id, quest, state, progress),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: progress,
        checklist: %{},
        reset: nil
      })

  defp accept(zone, guid, quest),
    do: assert({:ok, _} = Instance.quest_command(zone, guid, {:add, quest}))

  defp objectives(id, quest) do
    with %{objectives: objectives} <- Enum.find(MemoryStore.load(id), &(&1.id == quest)),
         do: objectives
  end

  defp alive(zone, ids, at),
    do: for(id <- ids, c <- creatures_of(zone, id, at, 70.0), c.entity.health > 0, do: c)

  # The living attackers of the wave just released, once all `count` are there.
  defp wave_units(zone, ids, count) do
    at =
      if @ghoul in ids,
        do: QuestHoldouts.get(@dusk_step).position,
        else: QuestHoldouts.get(@gate_step).position

    assert eventually(fn -> length(alive(zone, ids, at)) == count end, @patience),
           "#{length(alive(zone, ids, at))} of #{count}"

    alive(zone, ids, at)
  end

  defp kill(zone, units, guid),
    do: for(c <- units, do: damage(zone, c.entity.guid, guid, 10_000_000))

  defp next_wave(timeout \\ @patience) do
    r = PacketReader.new(await_packet(:server_path_soldier_hold_out_next_wave, timeout))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    {event, wave}
  end

  defp ending(timeout \\ @patience) do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_end, timeout))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end

  # ServerPathSoldierHoldoutStatus: event 14, a list of units (none here), unit 32, boss 1, mode 32, clock 32, wave 32.
  defp status(data) do
    r = PacketReader.new(data)
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, 0, r} = PacketReader.read_bits(r, 32)
    {:ok, _unit, r} = PacketReader.read_bits(r, 32)
    {:ok, _boss, r} = PacketReader.read_bits(r, 1)
    {:ok, mode, r} = PacketReader.read_bits(r, 32)
    {:ok, _clock, r} = PacketReader.read_bits(r, 32)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    %{event: event, mode: mode, wave: wave}
  end

  defp relay(test) do
    receive do
      message -> send(test, {:other, message})
    end

    relay(test)
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt(:math.pow(x1 - x2, 2) + :math.pow(y1 - y2, 2) + :math.pow(z1 - z2, 2))
end
