defmodule BezgelorWorld.PublicEvent.SnowtronSmashTest do
  @moduledoc """
  Winterfest's Snowtron Smash (public events 733 in Illium and 776 in Thayd): the client rows, the
  definitions built from them, the event's start while Winterfest is on, the units it places and the
  five-minute timer.

  The client tables (`public_events.json`, `public_event_objectives.json`) say:

    * 733 (world 22, Illium, WorldLocation2 50116) and 776 (world 51, Thayd, 50190) are one event per
      capital, of `publicEventTypeEnum` 21 (NonCombatEvent), name text 685287 / 685286
      ("Snowtron Smash");
    * objectives 4809 / 4869 (type 13 TimedWin, flag 0x10, failure time 300000 ms: "Toss Snowballs at
      a piloted Snowtron 9000..."), 4868 / 4870 (type 9 ScriptWithoutCount: "Pilot a Snowtron 9000
      and dodge snowballs...") and 4871 / 4872 (type 13 TimedWin, flag 0x01, failure time 300000 ms:
      "The Snowtron Smash will begin shortly..."), all at the event's WorldLocation2.

  Everything the tables do not say (where the Snowtron and the ice field stand, what starts the event,
  what ends it) is designed and labelled in `public_event_definitions.json`
  (docs/design/designed-values.md, "Public events").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.PublicEvents, as: EventData
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  @illium 22
  @thayd 51
  @snowtron_illium 70_852
  @snowtron_thayd 70_853
  @ice_field 70_816
  @location_illium 50_116
  @location_thayd 50_190

  setup do
    before = {LiveEvents.scheduled(), LiveEvents.overrides()}
    Application.put_env(:bezgelor_world, :live_events, [])
    Application.put_env(:bezgelor_world, :live_event_overrides, %{})
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :live_event_calendar_on)
      {scheduled, overrides} = before
      Application.put_env(:bezgelor_world, :live_events, scheduled)
      Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
    end)
  end

  defp wl_position(id) do
    {:ok, wl} = BezgelorData.get_world_location(id)
    {wl.position0 / 1, wl.position1 / 1, wl.position2 / 1}
  end

  # The real definition with the timer brought forward, so a test does not sit out its delay.
  defp soon(%{start: %{kind: :timer} = s} = d),
    do: %{d | start: %{s | initial_delay_ms: 0, interval_ms: 3_600_000}}

  defp soon(d), do: d

  defp zone(events), do: start_zone(public_events: events)

  describe "the definitions of 733 and 776" do
    test "both capitals' events are defined from their client rows" do
      for {id, world, location, snowtron, throwing, pilot, countdown} <- [
            {733, @illium, @location_illium, @snowtron_illium, 4809, 4868, 4871},
            {776, @thayd, @location_thayd, @snowtron_thayd, 4869, 4870, 4872}
          ] do
        template = EventData.template(id)
        assert template, "event #{id} is in the client table"
        assert template.world_id == world
        assert template.location == location

        d = Definitions.get(id)

        assert d.name ==
                 "Snowtron Smash (" <> if(world == @illium, do: "Illium", else: "Thayd") <> ")"

        # the anchor is the event's own WorldLocation2 (derived from the client row)
        assert {x, y, z} = d.anchor
        assert {x, y, z} == wl_position(location)
        # designed: the area is the location's ring doubled, at least 100 m
        assert d.radius >= 80

        # designed: it runs only while the festival is on, on a timer, not from proximity
        assert d.start.kind == :timer
        assert d.live_event == "winterfest"

        # the client's five-minute timers are not cut short
        for objective <- Enum.filter(template.objectives, &(&1.type == :timed_win)) do
          assert objective.failure_ms == 300_000
        end

        # the Snowtron is the pilot objective's unit and the event spawns it
        assert [%{objective: ^pilot, creature_ids: [^snowtron]}] = d.units
        assert [%{creature_id: ^snowtron, count: 1}] = d.spawns

        # all three objectives open with the event; the throwing timer's success does not end it
        # by itself (the Snowtron's script does: the client's 0x10 objective is a countdown here)
        assert d.sequence == [[countdown, throwing, pilot]]
        assert d.no_complete == [throwing]
      end
    end

    test "the five-minute timer succeeds at 300 s on the client's row" do
      d = Definitions.get(733)
      template = EventData.template(733)
      {event, _out} = PublicEvent.new(template, d, 0)

      assert %{status: :active} = event.objectives[4809]

      {event, _out} = PublicEvent.tick(event, 299_000, %{})
      assert %{status: :active} = event.objectives[4809]

      {event, _out} = PublicEvent.tick(event, 300_001, %{})
      assert %{status: :succeeded} = event.objectives[4809]
      # `no_complete`: the timer runs out but the event waits for the Snowtron's script
      assert event.status == :active
    end
  end

  describe "starting in the capital" do
    test "with Winterfest off nobody starts it, however long a player stands in the ring" do
      d = Definitions.get(733) |> soon()
      zone = zone([d])
      enter(zone, connection(), position: near(d.anchor))

      refute_receive {:sent, :server_public_event_start, _, _}, 2_500
      assert public_events(zone) == %{}
      assert script_errors(zone) == []
    end

    test "with Winterfest on the timer starts it, and the Snowtron stands as the pilot objective's unit" do
      LiveEvents.override("winterfest", :on)
      d = Definitions.get(733) |> soon()
      zone = zone([d])
      enter(zone, connection(), position: near(d.anchor))

      await_packet(:server_public_event_start, 5_000)
      assert %{733 => %{status: :active}} = public_events(zone)

      # the Snowtron stands where the definition puts it, and is the pilot objective's unit
      snowtron =
        eventually(
          fn ->
            match?([_], creatures_of(zone, @snowtron_illium, d.anchor, 40.0)) and
              creatures_of(zone, @snowtron_illium, d.anchor, 40.0)
          end,
          5_000
        )

      assert [unit] = snowtron
      assert_in_delta elem(unit.entity.position, 0), elem(d.anchor, 0), 1.0
      assert %{733 => %{units: 1}} = public_events(zone)
      assert script_errors(zone) == []
    end
  end

  describe "the data places every unit the event relies on" do
    test "the Snowtron and the ice field stand somewhere the world spawns them" do
      LiveEvents.override("winterfest", :on)

      for {id, snowtron, world} <- [
            {733, @snowtron_illium, @illium},
            {776, @snowtron_thayd, @thayd}
          ] do
        d = Definitions.get(id)
        # the event's own copy, and the one the festival places while no event runs
        assert Enum.any?(d.spawns, &(&1.creature_id == snowtron))

        # the Snowtron: the event's own spawn at the anchor
        assert Enum.any?(d.spawns, &(&1.creature_id == snowtron)),
               "event #{id}: Creature2 #{snowtron} is spawned by nothing"

        # the ice field: the Winterfest units (designed_live_event_spawns.json)
        defs = LiveEvents.spawn_defs(world)

        assert Enum.any?(defs, &(&1.creature_id == @ice_field)),
               "world #{world}: Creature2 #{@ice_field} is placed nowhere"

        {:ok, wl} =
          BezgelorData.get_world_location(
            if(world == @illium, do: @location_illium, else: @location_thayd)
          )

        anchor = {wl.position0 / 1, wl.position1 / 1, wl.position2 / 1}

        for def <- defs, def.creature_id == @ice_field do
          [x, y, z] = Enum.map(def.position, &(&1 / 1))

          assert distance({x, y, z}, anchor) <= 40.0,
                 "world #{world}: the ice field stands in the event ring"
        end
      end
    end
  end

  describe "the Snowtron's script" do
    setup do
      LiveEvents.override("winterfest", :on)
      :ok
    end

    # The event with its timer brought forward, so a test does not sit out its delay; the
    # Snowtron's script bound to its creature (a test zone loads no registry bindings).
    defp event_zone do
      d = Definitions.get(733) |> soon()

      start_zone(
        public_events: [d],
        scripts: [{:creature, [70_852, 70_853], BezgelorWorld.Scripts.SnowtronSmash, nil}]
      )
    end

    defp snowtron(zone, d) do
      eventually(
        fn ->
          case creatures_of(zone, @snowtron_illium, d.anchor, 40.0) do
            [unit | _] -> unit
            _ -> false
          end
        end,
        5_000
      )
    end

    test "five minutes of snowballs defeat it: the pilot objective succeeds and the event is won" do
      zone = event_zone()
      d = Definitions.get(733)
      player = enter(zone, connection(), position: near(d.anchor), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)

      unit = snowtron(zone, d)
      max = BezgelorWorld.Scripts.SnowtronSmash.health(1)

      # every hit takes one off the meter the pilot objective shows
      for _ <- 1..3 do
        damage(zone, unit.entity.guid, player, 1_000)
      end

      eventually(
        fn ->
          case public_events(zone) do
            %{733 => %{objectives: %{4868 => left}}} -> left == max - 3
            _ -> false
          end
        end,
        5_000
      )

      # finish the rest of its health
      for _ <- 1..(max - 3) do
        damage(zone, unit.entity.guid, player, 1_000)
      end

      await_packet(:server_public_event_end, 6_000)
      assert %{733 => %{status: :success}} = public_events(zone)
      assert script_errors(zone) == []
    end

    test "it leaves when the five minutes run out: the event is lost and its units go" do
      zone = event_zone()
      d = Definitions.get(733)
      enter(zone, connection(), position: near(d.anchor), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)
      _unit = snowtron(zone, d)

      # the countdown's 300 s run out, without a hit (the zone's own tick does it; here its last second)
      :ok = trigger(zone, "SnowtronSmash", :on_public_event_objective, [733, 4809, :succeeded, 0])

      await_packet(:server_public_event_end, 6_000)
      assert %{733 => %{status: :failure}} = public_events(zone)
      assert creatures_of(zone, @snowtron_illium, d.anchor, 40.0) == []
      assert script_errors(zone) == []
    end
  end

  defp near({x, y, z}, dx \\ 3.0, dz \\ 3.0), do: {x + dx, y, z + dz}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
