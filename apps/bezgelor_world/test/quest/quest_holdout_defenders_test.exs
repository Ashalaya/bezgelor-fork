defmodule BezgelorWorld.Quest.QuestHoldoutDefendersTest do
  @moduledoc """
  Who the players of a quest's holdout protect (`BezgelorData.QuestHoldouts`, a record's `defenders`; run by
  `BezgelorWorld.Scripts.PathHoldout`): in an event of the Defend kind they stand at places of their own round the
  holdout, are the window's health rings, can work on the unit it started with, lose it by their death, and go when it
  ends, at once or after they ran off. The record here is the test's own: a step of the client's tables whose event is
  of the Defend kind, played in an empty zone.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.QuestHoldouts
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{CreatureProperties, Faction}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.PathHoldout

  defmodule Starter do
    @moduledoc false
    use BezgelorWorld.Script, name: "DefendersTestStarter"

    @impl true
    def on_signal({:spawn, creature_id, position}, _data, _ctx),
      do: [{:spawn, creature_id, position, %{tag: :test}}]

    def on_signal({:run, plan, players}, _data, _ctx),
      do: [
        {:start_script, {:quest_holdout, plan.objective_id}, PathHoldout,
         %{plan: plan, participants: players, position: plan.position, beacon: nil}}
      ]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  # A step of the client's tables of a Defend event (PathSoldierEvent 489, type 1, two waves): "We Built This Sentry"
  # (8574), its fourth step. The test's own record puts it at its own place, with its own people.
  @quest 8574
  @step 15_308
  @event 489
  @place {100.0, 0.0, 100.0}
  # (the unit that starts it, 1.5 m south of the place: turned to it, a defender does not face the place)
  @unit_at {100.0, 0.0, 101.5}
  # (any object to start it with, any creature to defend, any spell with a cast time, any attacker)
  @unit 42_939
  @defender 42_936
  @other_defender 51_528
  @spell 52_758
  @attacker 51_527

  @success 9
  @fail_defence 2
  @script_cancel 8
  @patience 30_000

  describe "a record's defenders" do
    test "one creature at every place, or one for each place; a cast and a run-off as given" do
      plan = QuestHoldouts.from_record(record())
      assert %{type: 1, defend: [@defender, @defender, @defender], defend_leave: nil} = plan
      assert plan.defend_at == [{103.0, 0.0, 100.0}, {97.0, 0.0, 102.0}, {97.0, 0.0, 98.0}]
      assert plan.defend_cast == %{spell: @spell, after_ms: 500}

      plan =
        QuestHoldouts.from_record(
          record(%{
            "creatures" => [@defender, @other_defender, @defender],
            "cast" => nil,
            "leave" => %{"after_ms" => 1_000, "speed" => 8, "distance" => 20}
          })
        )

      assert %{defend: [@defender, @other_defender, @defender], defend_cast: nil} = plan
      assert plan.defend_leave == %{after_ms: 1_000, speed: 8.0, to: nil, distance: 20.0}

      plan = QuestHoldouts.from_record(record(%{"leave" => %{"speed" => 8, "to" => [0, 0, 0]}}))
      assert plan.defend_leave == %{after_ms: 0, speed: 8.0, to: {0.0, 0.0, 0.0}, distance: nil}

      assert_raise ArgumentError, fn ->
        QuestHoldouts.from_record(record(%{"creatures" => [@defender]}))
      end

      # (a run-off without its way or its pace would fail at the end of the run)
      for leave <- [%{"speed" => 8}, %{"speed" => 0, "distance" => 20}, %{"distance" => 20}] do
        assert_raise ArgumentError, fn ->
          QuestHoldouts.from_record(record(%{"leave" => leave}))
        end
      end

      # (the run is not over while they run off: a pose or a walk due then would be skipped)
      assert_raise ArgumentError, fn ->
        record(%{"leave" => %{"speed" => 8, "distance" => 20}})
        |> Map.put("poses", [[@other_defender, 38_184, 1_000]])
        |> QuestHoldouts.from_record()
      end
    end

    test "a player can't hurt any record's defenders, nor they a player, whatever other steps name them" do
      for creature <- QuestHoldouts.defenders(), faction <- [166, 167] do
        unit = %{
          type: :creature,
          creature_id: creature,
          faction: CreatureProperties.faction(creature)
        }

        player = %{type: :player, faction: faction, reputation: %{}}
        assert Faction.protected_defender?(unit), "#{creature}"
        refute Faction.units_hostile?(player, unit), "#{creature} by #{faction}"
        refute Faction.units_hostile?(unit, player), "#{creature} on #{faction}"
      end
    end

    test "no record lists among its attackers one it defends, and no step has two records" do
      ids = for h <- QuestHoldouts.all(), do: h.objective_id
      assert ids == Enum.uniq(ids)

      for h <- QuestHoldouts.all(),
          %{spawns: spawns} <- h.waves,
          {creature, _} <- spawns,
          do: refute(creature in h.defend, "#{h.name}: #{creature}")
    end

    test "a record without them has none" do
      plan = QuestHoldouts.from_record(Map.delete(record(), "defenders"))
      assert %{defend: [], defend_at: [], defend_cast: nil, defend_leave: nil} = plan
    end
  end

  describe "a run" do
    setup do
      id = 98_000 + 10 * System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      world_id = 970_000 + System.unique_integer([:positive])
      zone = start_zone(world_id: world_id, scripts: [{:map, [world_id], Starter, nil}])
      {:ok, id: id, zone: zone}
    end

    test "they stand at their places turned to the unit it started with, are in the window, and work on the unit it started with",
         %{
           id: id,
           zone: zone
         } do
      {guid, unit} = ready(zone, id)
      run(zone, record(), guid)
      units = await_defenders(zone, 3)
      plan = QuestHoldouts.from_record(record())

      for at <- plan.defend_at do
        d = Enum.min_by(units, &distance(&1.entity.position, at))
        assert distance(d.entity.position, at) < 0.5
      end

      # (as they were spawned: their cast turns them to the unit too, so their facing later says nothing)
      spawned =
        for {"PathHoldout", {:spawn, @defender, at, %{yaw: yaw}}} <- actions(zone), do: {at, yaw}

      assert Enum.sort(for {at, _} <- spawned, do: at) == Enum.sort(plan.defend_at)

      for {at, yaw} <- spawned do
        assert_in_delta angle(yaw - facing(at, @unit_at)), 0.0, 0.05
        assert abs(angle(facing(at, @unit_at) - facing(at, @place))) > 0.2
      end

      # (the status that lists them comes before the first wave, 7 s later: the one sent as it starts lists nobody; its
      # clock, the time the run has run, says when the server sent it: 1 ms after the start)
      assert %{units: in_window, mode: 2, wave: 0xFFFFFFFF, clock: clock} = window()
      assert clock < 1_000, "sent #{clock} ms after the start"
      assert Enum.sort(in_window) == Enum.sort(for d <- units, do: d.entity.guid)

      # (each of them at the unit, 0.5 s after the start, then again as the cast ends)
      casts = for _ <- 1..3, do: spell_start(await_spell_start(@spell, 3_000))

      assert Enum.sort(for {caster, _} <- casts, do: caster) ==
               Enum.sort(for d <- units, do: d.entity.guid)

      assert Enum.all?(casts, fn {_, target} -> target == unit end)
      assert spell_start(await_spell_start(@spell, 4_000)) in casts
    end

    test "won, they go at once and the step is done", %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)
      run(zone, record(), guid)
      await_defenders(zone, 3)
      win(zone, guid)
      assert ending() == {@event, @success}
      assert eventually(fn -> defenders(zone) == [] end, @patience)
      assert eventually(fn -> objectives(id) == [0, 0, 0, 1, 0] end, @patience)
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
    end

    test "their death loses it, and they go", %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)
      run(zone, record(), guid)
      for d <- await_defenders(zone, 3), do: damage(zone, d.entity.guid, guid, 100_000_000)
      assert ending() == {@event, @fail_defence}
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
      assert objectives(id) == [0, 0, 0, 0, 0]
    end

    test "with a run-off they run straight out from the place, then go, and the run is over then",
         %{
           id: id,
           zone: zone
         } do
      {guid, _unit} = ready(zone, id)

      run(
        zone,
        record(%{"leave" => %{"after_ms" => 3_000, "speed" => 5, "distance" => 20}}),
        guid
      )

      units = await_defenders(zone, 3)
      win(zone, guid)
      assert ending() == {@event, @success}

      # (still there after the end, and the run with them)
      assert length(defenders(zone, 40.0)) == 3
      assert script(zone, "PathHoldout") != nil

      offs =
        for {"PathHoldout", {:timer, {:defender_off, unit}, 3_000, to}} <- actions(zone),
            do: {unit, to}

      assert Enum.sort(for {unit, _} <- offs, do: unit) ==
               Enum.sort(for d <- units, do: d.entity.guid)

      for {unit, to} <- offs do
        d = Enum.find(units, &(&1.entity.guid == unit))
        assert_in_delta flat(to, @place), flat(d.entity.position, @place) + 20.0, 0.1
      end

      # (20 m at 5 m/s after 3 s)
      assert {"PathHoldout", {:timer, :defenders_gone, 7_000}} in actions(zone)

      assert eventually(
               fn ->
                 moved =
                   for {"PathHoldout", {:move_to, unit, _to, 5.0}} <- actions(zone), do: unit

                 Enum.sort(Enum.uniq(moved)) == Enum.sort(for {unit, _} <- offs, do: unit)
               end,
               @patience
             )

      assert eventually(fn -> defenders(zone, 40.0) == [] end, @patience)
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
    end

    test "a script reload takes them away at once, while it runs and during their run-off", %{
      id: id,
      zone: zone
    } do
      {guid, _unit} = ready(zone, id)
      leave = %{"after_ms" => 3_000, "speed" => 5, "distance" => 20}
      run(zone, record(%{"leave" => leave}), guid)
      await_defenders(zone, 3)
      reload(zone)
      assert ending() == {@event, @script_cancel}
      assert eventually(fn -> defenders(zone, 40.0) == [] end, @patience)

      # (a run-off that would keep them 30 s after the end: gone within 10 s, the reload took them)
      run(zone, record(%{"leave" => %{leave | "after_ms" => 30_000}}), guid)
      await_defenders(zone, 3)
      win(zone, guid)
      assert ending() == {@event, @success}
      assert length(defenders(zone, 40.0)) == 3
      reload(zone)
      assert eventually(fn -> defenders(zone, 40.0) == [] end, 10_000)
    end
  end

  defp record(defenders \\ %{}) do
    {x, y, z} = @place

    %{
      "objective_id" => @step,
      "quest_id" => @quest,
      "name" => "test",
      "place" => [x, y, z],
      "start" => %{"on" => "use", "creature_id" => @unit},
      "clear_pause_ms" => 1_000,
      "waves" => [[[@attacker, 1]], [[@attacker, 1]]],
      "defenders" =>
        Map.merge(
          %{
            "creature_id" => @defender,
            "at" => [[x + 3, y, z], [x - 3, y, z + 2], [x - 3, y, z - 2]],
            "cast" => %{"spell" => @spell, "after_ms" => 500}
          },
          defenders
        )
    }
  end

  # The player at the place, on the step, and the unit that starts it.
  defp ready(zone, id) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0],
      checklist: %{},
      reset: nil
    })

    {x, y, z} = @place

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 6.0, y, z + 6.0},
        character: [level: 47],
        health: 5_000_000
      )

    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    signal(zone, {:spawn, @unit, @unit_at})

    [point] =
      eventually(
        fn ->
          match?([_], creatures_of(zone, @unit, @unit_at, 1.0)) and
            creatures_of(zone, @unit, @unit_at, 1.0)
        end,
        @patience
      )

    {guid, point.entity.guid}
  end

  defp run(zone, record, guid) do
    signal(zone, {:run, QuestHoldouts.from_record(record), [guid]})
    assert eventually(fn -> script(zone, "PathHoldout") end, @patience)
  end

  defp reload({world, instance}),
    do: send(GenServer.whereis(Instance.via_tuple(world, instance)), :scripts_reloaded)

  defp signal(zone, name) do
    [%{id: starter}] = for s <- script_list(zone), s.name == "DefendersTestStarter", do: s
    Instance.scripts(zone, {:trigger, starter, :on_signal, [name, nil]})
  end

  # Both waves come and die (the second 1 s after the first is dead, the record's pause).
  defp win(zone, guid) do
    for _wave <- [0, 1] do
      attackers =
        eventually(
          fn ->
            living =
              for c <- creatures_of(zone, @attacker, @place, 30.0), c.entity.health > 0, do: c

            living != [] and living
          end,
          @patience
        )

      assert attackers
      for c <- attackers, do: damage(zone, c.entity.guid, guid, 100_000_000)
    end
  end

  defp defenders(zone, range \\ 10.0),
    do: for(c <- creatures_of(zone, @defender, @place, range), c.entity.health > 0, do: c)

  defp await_defenders(zone, count) do
    assert eventually(fn -> length(defenders(zone)) == count end, @patience),
           inspect(defenders(zone))

    defenders(zone)
  end

  defp objectives(id),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == @quest && &1.objectives))

  defp ending do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_end, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end

  # The first status that names some of them (the one sent as the run starts comes before they are there).
  defp window do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_status, @patience))
    {:ok, @event, r} = PacketReader.read_bits(r, 14)
    {:ok, count, r} = PacketReader.read_bits(r, 32)

    {units, r} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {:ok, unit, r} = PacketReader.read_bits(r, 32)
        {:ok, _value, r} = PacketReader.read_bits(r, 32)
        {unit, r}
      end)

    {:ok, _beacon, r} = PacketReader.read_bits(r, 32)
    {:ok, _boss, r} = PacketReader.read_bits(r, 1)
    {:ok, mode, r} = PacketReader.read_bits(r, 32)
    {:ok, clock, r} = PacketReader.read_bits(r, 32)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    if units == [], do: window(), else: %{units: units, mode: mode, wave: wave, clock: clock}
  end

  # {caster, primary target} of a ServerSpellStart
  defp spell_start(data) do
    r = PacketReader.new(data)
    {:ok, _cast, r} = PacketReader.read_uint32(r)
    {:ok, _spell, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, r} = PacketReader.read_uint32(r)
    {:ok, _, r} = PacketReader.read_uint16(r)
    {:ok, target, _} = PacketReader.read_uint32(r)
    {caster, target}
  end

  defp facing({x, _, z}, {lx, _, lz}), do: :math.atan2(-(lx - x), -(lz - z))
  defp angle(a), do: :math.atan2(:math.sin(a), :math.cos(a))
  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
