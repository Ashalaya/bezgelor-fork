defmodule BezgelorWorld.Quest.YatishsUltimatumTest do
  @moduledoc """
  "Yatish's Ultimatum" (7404, Malgrave, #2539). Walking up to the mound did the step "Plant and defend the Lopp
  Banner", with no banner planted and no Falkrin come. A recording shows a holdout: planting the banner starts five
  waves of the Scourwind, and a Lopp banner stands on the mound while it runs (`BezgelorData.QuestHoldouts`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry

  @quest 7404
  @step 13_592
  @event 365
  @mound 36_126
  @banner 8418
  @at_mound {2205.55, -780.84, 3069.78}
  @beside {2207.0, -780.8, 3068.5}
  @outside {2250.0, -790.0, 3060.0}
  @far_away {2205.55, -780.84, 2900.0}

  @mudrunner 36_112
  @skullthumper 36_113
  @raider 36_114
  @perchmaster 36_115
  @scourwind [@mudrunner, @skullthumper, @raider, @perchmaster]

  # The WorldLocation2 rows the attackers come from
  @southeast 28_332
  @south 28_333
  @west 28_334
  @southwest 28_335

  # {who comes, the places they come from, one each}
  @waves [
    {%{@skullthumper => 1}, [@southwest]},
    {%{@mudrunner => 3}, [@southeast, @south, @southwest]},
    {%{@mudrunner => 4}, [@southeast, @south, @west, @southwest]},
    {%{@raider => 2}, [@southwest, @west]},
    {%{@perchmaster => 1}, [{:any, [@west, @southeast]}]}
  ]

  @success 9
  @fail_leave 5
  @patience 30_000

  describe "the data" do
    test "the holdout is the step's event, started by planting the banner in the mound" do
      assert %{
               quest_id: @quest,
               event: @event,
               start: {:use, @mound},
               world: 1061,
               type: 0,
               initial_spawn_time: 5_000,
               max_time_between_waves: 30_000,
               max_event_time: 240_000,
               clear_pause_ms: 10_000
             } = QuestHoldouts.get(@step)
    end

    test "each attacker comes from a place of the client's round the mound; the Perchmaster's is one of two" do
      for {{who, places}, wave} <- Enum.zip(@waves, QuestHoldouts.get(@step).waves) do
        assert Map.new(Enum.group_by(wave.spawns, &elem(&1, 0), &elem(&1, 1)), fn {c, n} ->
                 {c, Enum.sum(n)}
               end) == who

        assert length(wave.from) == length(places)

        for {from, place} <- Enum.zip(wave.from, places) do
          case {from, place} do
            {{:any, points}, {:any, rows}} ->
              for {p, row} <- Enum.zip(points, rows), do: assert(off(p, row) < 0.2)

            {point, row} ->
              assert off(point, row) < 0.2
          end
        end
      end
    end
  end

  describe "the holdout" do
    setup do
      id = 97_000 + 10 * System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      scripts = for {module, args} <- Registry.lookup(:map, 1061), do: {:map, :all, module, args}

      zone =
        start_zone(
          world_id: 1061,
          instance_id: 886_000 + System.unique_integer([:positive]),
          scripts: scripts
        )

      {:ok, id: id, zone: zone}
    end

    test "walking up to the mound does not do the step, nor start it", %{id: id, zone: zone} do
      guid = at_mound(zone, id)

      # (the quest log looks at its markers when a player moves: into this one from outside its 14 m)
      for to <- [@outside, @at_mound], do: Instance.player_moved(zone, guid, to, {0.0, 0.0, 0.0})
      {:ok, %{objectives: [step | _]}} = Info.get(@quest)
      refute ObjectiveRules.location_objective?(step)
      trigger(zone, "QuestHoldouts", :on_timer, [:check, nil])
      assert objectives(id) == [0, 0]
      assert script(zone, "PathHoldout") == nil
      assert banners(zone) == []
    end

    # (five waves, and the client's parser on every packet: more than a minute on a busy machine)
    @tag timeout: 180_000
    test "planting the banner starts it; the banner stands until the last wave's death does the step",
         %{
           id: id,
           zone: zone
         } do
      guid = at_mound(zone, id)
      plant(zone, guid)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)

      # (the first wave comes by itself, 5 s later; the others when the test says so, however slow the machine)
      hold_timers(zone, run.id, 6_000)

      assert [banner] = eventually(fn -> some(banners(zone)) end, @patience)
      assert %{passive: true, invulnerable: true} = banner.script_flags
      # (turned as the mound is)
      [mound] = creatures_of(zone, @mound, @at_mound, 3.0)
      assert_in_delta elem(banner.spawn_def.rotation, 0), hd(mound.spawn_def.rotation), 0.01

      for {{wave, places}, i} <- Enum.with_index(@waves) do
        if i > 0, do: trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
        units = living(zone, wave)
        assert objectives(id) == [0, 0]
        assert [_] = banners(zone)

        for c <- units do
          rows = Enum.flat_map(places, fn p -> if is_tuple(p), do: elem(p, 1), else: [p] end)
          assert Enum.any?(rows, &(off(c.spawn_position, &1) < 0.2)), inspect(c.spawn_position)
        end

        assert units |> Enum.map(& &1.spawn_position) |> Enum.uniq() |> length() == length(units)

        before = wave_timers(zone)
        for c <- units, do: damage(zone, c.entity.guid, guid, 10_000_000)

        # (read after the kill: the packet can lag, and the pause is cut short 20 s after the wave came)
        assert next_wave() == {@event, i}

        if i < 4 do
          assert eventually(fn -> wave_timers(zone) != before end, @patience),
                 "no pause after wave #{i + 1}"

          assert List.last(wave_timers(zone)) == 10_000, inspect(wave_timers(zone))
        end
      end

      assert ending() == {@event, @success}
      assert eventually(fn -> hd(objectives(id)) == 1 end, @patience)
      assert eventually(fn -> banners(zone) == [] end, @patience)
      assert [_] = creatures_of(zone, @mound, @at_mound, 3.0)
      assert script_errors(zone) == []
    end

    test "the banner goes at once when it is lost, and it can be planted again", %{
      id: id,
      zone: zone
    } do
      guid = at_mound(zone, id)
      plant(zone, guid)
      assert [first] = eventually(fn -> some(banners(zone)) end, @patience)

      # (planted again while it runs, nothing starts anew: the script is told of the use, which a cast would tell it later)
      trigger(zone, "QuestHoldouts", :on_activate, [
        %{guid: guid},
        %{creature_id: @mound},
        :activate
      ])

      assert [same] = banners(zone)
      assert same.entity.guid == first.entity.guid
      Instance.update_entity(zone, guid, &%{&1 | position: @far_away})
      assert ending() == {@event, @fail_leave}
      assert eventually(fn -> banners(zone) == [] end, @patience)
      assert spawned_banners(zone) == 1

      Instance.update_entity(zone, guid, &%{&1 | position: @beside})
      plant(zone, guid)
      assert [second] = eventually(fn -> some(banners(zone)) end, @patience)
      assert second.entity.guid != first.entity.guid
      assert objectives(id) == [0, 0]
      assert script_errors(zone) == []
    end
  end

  defp at_mound(zone, id) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0],
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [level: 45],
        health: 5_000_000
      )

    # (they hit for as long as the test takes: on a busy machine they kill)
    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp plant(zone, guid) do
    [mound] = creatures_of(zone, @mound, @at_mound, 3.0)
    Instance.activate_unit(zone, guid, mound.entity.guid)
  end

  defp banners(zone), do: creatures_of(zone, @banner, @at_mound, 3.0)

  defp spawned_banners(zone),
    do: Enum.count(actions(zone), &match?({_, {:spawn, @banner, _, _}}, &1))

  defp some([]), do: nil
  defp some(list), do: list

  defp living(zone, wave) do
    ours = fn ->
      for kind <- @scourwind,
          c <- creatures_of(zone, kind, @at_mound, 80.0),
          c.entity.health > 0,
          do: c
    end

    kinds = fn -> Enum.frequencies_by(ours.(), & &1.entity.creature_id) end
    assert eventually(fn -> kinds.() == wave end, @patience), inspect(kinds.())
    ours.()
  end

  # How far a point lies from a WorldLocation2 row, on the ground.
  defp off(point, row) do
    {:ok, at} = Store.get_world_location(row)
    {x, z} = {elem(point, 0), elem(point, tuple_size(point) - 1)}
    :math.sqrt((x - at.position0) ** 2 + (z - at.position2) ** 2)
  end

  # The times of the run's :wave timers, in the order they were set (the zone keeps its last 100 actions: read soon).
  defp wave_timers(zone), do: for({_, {:timer, :wave, ms}} <- actions(zone), do: ms)

  defp objectives(id),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == @quest && &1.objectives))

  defp next_wave do
    r = PacketReader.new(await_packet(:server_path_soldier_hold_out_next_wave, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    {event, wave}
  end

  defp ending do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_end, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end
end
