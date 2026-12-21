defmodule BezgelorWorld.Quest.QuestHoldoutsTest do
  @moduledoc """
  Quest steps that are a holdout (`BezgelorData.QuestHoldouts`, `BezgelorWorld.Scripts.QuestHoldouts`): "Defend the
  Gate" (4954, Galeras, #1294) and "Ravenous Dusk" (6900, Celestion, #1332). Their CompleteEvent step was read as
  naming a public event the server does not run, so its marker did it and no enemy came. Recordings show a holdout:
  three waves, the holdout window, and the step done when the last wave is dead.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.{CreatureCombat, PlayerQuests}

  @gate 4954
  @gate_step 7260
  @dusk 6900
  @dusk_step 12_928
  @charge 32_826

  @soldier 19_174
  @cadet 19_694
  @ghoul 33_741
  @wight 33_742
  @malignant 33_743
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
               @gate_step,
               @dusk_step
             ]

      for h <- QuestHoldouts.all() do
        {:ok, info} = Info.get(h.quest_id)
        assert %{type: 25, data: event} = Enum.find(info.objectives, &(&1.id == h.objective_id))
        assert h.event == event

        waves =
          for w <- Store.list(:path_soldier_event_waves), w.pathSoldierEventId == event, do: w

        assert length(waves) == length(h.waves), h.name
        assert h.provenance in ["reference", "derived", "guess"] and h.basis != ""
      end
    end

    test "the attackers are the rows the client's tables describe as the quest's holdout" do
      for h <- QuestHoldouts.all(), %{spawns: spawns} <- h.waves, {creature, count} <- spawns do
        {:ok, row} = Store.get_creature_full(creature)
        assert row.description =~ "Q#{h.quest_id} Holdout", "#{h.name}: #{creature}"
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

  # -- helpers -------------------------------------------------------------------------------------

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

  defp zone(_context) do
    id = 83_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    # The map scripts of world 51 as production binds them.
    scripts = for {module, args} <- Registry.lookup(:map, 51), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 51,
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
