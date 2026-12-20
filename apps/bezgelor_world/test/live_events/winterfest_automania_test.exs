defmodule BezgelorWorld.LiveEvents.WinterfestAutoManiaZoneTest.Steps do
  @moduledoc false
  # Succeeds a step the test names, as the Ferris Wheel station's own test does: the run's steps
  # before AutoMania's are walked through here, so that the run reaches the station as a group does,
  # and the station's own display step is then examined for real.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.WinterfestAutoManiaTest do
  @moduledoc """
  The AutoMania station of Protostar Winterfest's SuperMall (public event 679, world 3094): the store
  as the instance places it, the station's lines in the mall's data, and what the engine and the
  station's script do with them.

  Retail: the group gathers inside the upstairs AutoMania store (4526), examines the mount displays
  ("Examine the mount displays while avoiding the Salesbots and Helperbots", 4568: 18 activations of
  TargetGroup 12429) and the Chua mount display (5102), and must "checkout and examine all the mount
  displays before the time runs out" (4527, 210 s), while the Salesbots and Helperbots roam and attack
  ("Don't die from the Salesbots and Helperbots", 4525, optional). The displays' group is six units
  (68507, 68508, 68509, 68510, 68511, 68513): the eighteen activations are a group of three's
  examinations, each unit once per member (`Zone.Instance` counts a unit once per player). The mall
  admits one to five players, and the zone spends a display for a player until its next life (300 s,
  the spawn's own respawn time or the default), so the definition counts the step at six, the six
  displays one player has (`counts`, designed: docs/design/designed-values.md, "The AutoMania
  station", "The display step counts six, not the client's eighteen").

  The step order belongs to the 679 definition (`public_event_definitions.json`); these tests drive
  the station's own steps. The units the station counts and the ones that attack the group stand in
  `instances/protostar-supermall.json`; a unit the world never places makes the station impossible.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Instances
  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Scripts.Winterfest.AutoMania
  alias BezgelorWorld.Test.SpellPacketDecode

  @event 679
  @mall 3094

  # The station's own objectives: the gather inside the store, the display count with the Chua
  # display, the 210 s gate and the optional "don't die".
  @gather 4526
  @displays 4568
  @chua 5102
  @gate 4527
  @no_deaths 4525

  # The store's units: the gather marker, the displays (TargetGroup 12429) and the bots.
  @marker 68_270
  @display_ids [68_507, 68_508, 68_509, 68_510, 68_511, 68_513]
  @chua_display 68_509
  @salesbots [68_266, 72_461, 72_464, 72_468]
  @helperbot 68_286
  @bots @salesbots ++ [@helperbot]

  # Friendly To All, the faction the bots stand at while no station runs (designed).
  @friendly 219

  @player %{guid: 0x2000_0001, character_id: 1, name: "Shopper", class: 1, path: 0, level: 20}
  @members [
    @player,
    %{@player | guid: 0x2000_0002, character_id: 2, name: "Browser"},
    %{@player | guid: 0x2000_0003, character_id: 3, name: "Customer"}
  ]

  # The definition as the server reads it, with the station's own steps in the order the run plays
  # them (the gather, then the displays and the Chua display together). The 679 file's own sequence
  # is checked on its own below.
  defp definition do
    Definitions.get(@event)
    |> Map.put(:sequence, [[@gather], [@displays, @chua]])
    |> Map.put(:start, %{kind: :script})
  end

  defp started do
    {e, _out} = PublicEvent.new(Data.template(@event), definition(), 0)
    Enum.reduce(@members, e, fn p, e -> elem(PublicEvent.join(e, p, 0), 0) end)
  end

  # The group stands at the marker inside the store: the gather succeeds and the station opens.
  defp at_the_station do
    {e, _out} = PublicEvent.tick(started(), 1_000, %{@gather => 3})
    e
  end

  defp examine(e, guid, creature_id) do
    {e, _} = PublicEvent.credit(e, guid, {:activate, creature_id, [12_429]}, 2_000)
    e
  end

  # Every member examines every display once. Under the definition's `counts` (six) the first member's
  # pass is already the step; the rest is for the group of three the client's eighteen is written for.
  defp examine_all(e) do
    Enum.reduce(@members, {e, []}, fn p, {e, out} ->
      Enum.reduce(@display_ids, {e, out}, fn id, {e, out} ->
        {e, more} = PublicEvent.credit(e, p.guid, {:activate, id, [12_429]}, 2_000)
        {e, out ++ more}
      end)
    end)
  end

  # -- the store as the instance places it ------------------------------------------------

  defp spawns, do: Instances.spawns(Instances.for_world(@mall), :normal)

  defp placed(creature_id), do: Enum.filter(spawns(), &(&1.creature_id == creature_id))

  test "the store places the six mount displays the station counts, the Chua display among them" do
    displays = for s <- spawns(), s.creature_id in @display_ids, do: s

    assert Enum.sort(Enum.map(displays, & &1.creature_id)) == @display_ids,
           "the store places #{inspect(Enum.sort(Enum.map(displays, & &1.creature_id)))} mount displays"

    # Every placed display is one the client's TargetGroup 12429 credits.
    assert Enum.all?(
             displays,
             &(BezgelorWorld.Quest.Relations.target_groups(&1.creature_id) == [12_429])
           )

    # The Chua display is one of them, once.
    assert length(placed(@chua_display)) == 1
  end

  test "the gather marker and the roaming bots stand in the store, friendly at rest" do
    marker = placed(@marker)
    assert length(marker) == 1
    {x, _y, z} = hd(marker).position
    assert_in_delta x, 581.6, 1.0
    assert_in_delta z, 446.1, 1.0

    # The client's own units: four Salesbots and a Helperbot of the AutoMania store (PO4483), the
    # script's own list, so a bot it turns is a bot the mall places.
    assert Enum.sort(AutoMania.bots()) == Enum.sort(@bots)

    for id <- AutoMania.bots() do
      bot = placed(id)
      assert length(bot) == 1, "creature #{id} stands #{length(bot)} times in the mall"

      # The station makes them hostile while it runs (the script); standing in the mall at large
      # they are Friendly To All, so no other station of the run is attacked.
      assert hd(bot).faction1 == @friendly
      assert hd(bot).faction2 == @friendly

      {x, _y, z} = hd(bot).position
      assert_in_delta(x, 581.6, 30.0)
      assert_in_delta(z, 446.1, 30.0)
    end
  end

  test "the client's row gives the Salesbots a hostile faction and the Helperbot a friendly one" do
    # The module doc and the designed-values entry say so, and the script acts on it: the four
    # Salesbots are the client's own hostile row, the Helperbot is not.
    for id <- @salesbots do
      {:ok, row} = BezgelorData.Store.get_creature_full(id)
      assert row.factionId == 218, "Salesbot #{id} carries faction #{row.factionId}"
    end

    {:ok, helper} = BezgelorData.Store.get_creature_full(@helperbot)
    assert helper.factionId == 219

    # All five stand Friendly To All in the mall (designed), the Station's own list of them.
    assert Enum.sort(AutoMania.bots()) == Enum.sort(@bots)
    assert AutoMania.friendly_faction() == @friendly
  end

  test "the display's own TargetGroup is the credit rule: no other unit counts" do
    refute BezgelorWorld.Quest.Relations.target_groups(68_238) == [12_429]
    refute BezgelorWorld.Quest.Relations.target_groups(@marker) == [12_429]
    refute BezgelorWorld.Quest.Relations.target_groups(@helperbot) == [12_429]
    assert BezgelorWorld.Quest.Relations.target_groups(@chua_display) == [12_429]
  end

  # -- the station's lines in the 679 definition ------------------------------------------

  test "the run plays the store as a step of its own after its gather" do
    sequence = Definitions.get(@event).sequence

    assert Enum.any?(sequence, &(&1 == [@gather])), "the gather is not a step of the run"

    assert Enum.any?(sequence, &(&1 == [@displays, @chua])),
           "the displays are not a step of the run"

    gather = Enum.find_index(sequence, &(&1 == [@gather]))
    display = Enum.find_index(sequence, &(&1 == [@displays, @chua]))
    assert gather + 1 == display
  end

  # The mall admits one to five players (`instances/protostar-supermall.json`, `group_size`), and the
  # zone counts a display once per player per unit life: a group of one or two reaches at most twelve of
  # the client's eighteen examinations before the 210 s gate has failed, and a second pass only after the
  # units' 300 s life. The definition therefore counts the six displays the group has, so that the step
  # is met by one pass (docs/design/designed-values.md, "The AutoMania station").
  test "the data counts the display step at six, the group's one pass over the six displays" do
    assert Definitions.get(@event).counts[@displays] == 6

    # The client's own row keeps its eighteen: that is a group of three, and the number the client shows.
    assert PublicEvent.required(%{
             dynamic_max: 0,
             def: Enum.find(Data.template(@event).objectives, &(&1.id == @displays))
           }) == 18
  end

  test "the data opens the station's gate and its optional with the display count" do
    d = Definitions.get(@event)

    assert @gate in Map.get(d.alongside, @displays, [])
    assert @no_deaths in Map.get(d.alongside, @displays, [])
    assert @gate in Map.get(d.succeed_with, @displays, [])
    assert @no_deaths in Map.get(d.succeed_with, @displays, [])
    assert @gate in d.may_fail
    assert @no_deaths in d.may_fail
    assert @gate in d.not_required
    assert @no_deaths in d.not_required
  end

  test "the client gives the station its 210-second gate beside the display count" do
    template = Data.template(@event)
    gate = Enum.find(template.objectives, &(&1.id == @gate))
    displays = Enum.find(template.objectives, &(&1.id == @displays))
    chua = Enum.find(template.objectives, &(&1.id == @chua))
    gather = Enum.find(template.objectives, &(&1.id == @gather))

    assert gate.type == :script
    assert gate.failure_ms == 210_000
    assert gate.category == :optional
    assert displays.type == :activate_target_group
    assert displays.object_id == 12_429
    assert displays.count == 18
    assert displays.category == :main
    assert chua.type == :activate_target_group
    assert chua.object_id == 12_429
    assert chua.count == 1
    assert gather.type == :participants_in_trigger_volume
  end

  # -- what the engine does with them ----------------------------------------------------

  test "the gather opens the station: the display count, the Chua display and the 210-second gate" do
    e = at_the_station()

    assert e.objectives[@gather].status == :succeeded
    assert e.objectives[@displays].status == :active
    assert PublicEvent.required(e.objectives[@displays]) == 6
    assert e.objectives[@chua].status == :active
    assert PublicEvent.required(e.objectives[@chua]) == 1

    # The gate and the optional open with the count; the gate is not a step the run waits for.
    assert e.objectives[@gate].status == :active
    assert e.objectives[@gate].def.failure_ms == 210_000
    assert e.objectives[@no_deaths].status == :active
    assert e.status == :active
  end

  test "examining a display counts one; the group's six are the station, in time" do
    e = at_the_station()
    assert PublicEvent.crediting(e, {:activate, @chua_display, [12_429]}) == [@displays, @chua]

    e = examine(e, @player.guid, 68_507)
    assert e.objectives[@displays].count == 1
    assert e.objectives[@displays].status == :active

    # One player's pass over the six displays is the step (`counts`: 6, the mall's one-player group).
    e =
      Enum.reduce(@display_ids -- [68_507], e, fn id, e -> examine(e, @player.guid, id) end)

    assert e.objectives[@displays].status == :succeeded
    assert e.objectives[@displays].count == 6
    assert e.objectives[@chua].status == :succeeded
    # In time: the gate and the optional close with it rather than running out.
    assert e.objectives[@gate].status == :succeeded
    assert e.objectives[@no_deaths].status == :succeeded
    assert PublicEvent.contribution(e, @player.character_id) > 0
  end

  test "a group of three reaches the six in one pass too" do
    e = at_the_station()

    # The first member examines all six: the step is met before the others touch a display.
    {e, out} =
      Enum.reduce(@display_ids, {e, []}, fn id, {e, out} ->
        {e, more} = PublicEvent.credit(e, @player.guid, {:activate, id, [12_429]}, 2_000)
        {e, out ++ more}
      end)

    assert e.objectives[@displays].status == :succeeded
    assert e.objectives[@displays].count == 6
    assert Enum.any?(transitions(out), &match?({:objective, @gate, :succeeded, _}, &1))
  end

  test "the Chua display is one of the eighteen and a step of its own: examining it once is enough" do
    e = at_the_station()

    {e, out} = PublicEvent.credit(e, @player.guid, {:activate, @chua_display, [12_429]}, 2_000)
    assert e.objectives[@displays].count == 1
    assert e.objectives[@chua].status == :succeeded
    assert Enum.any?(transitions(out), &match?({:objective, @chua, :succeeded, _}, &1))
    # Its own step done is not the station: the six displays still stand.
    assert e.objectives[@gate].status == :active
    assert e.objectives[@displays].status == :active
  end

  # (4527 is category Optional, so the engine would leave the run standing on its failure even
  # without the definition's line; `may_fail` is written for the shape the base's Deals station has,
  # 4543 listed the same way, and keeps a future change of the category from failing the run.)
  test "out of time: the 210-second gate fails and the display count stays open for the run" do
    e = at_the_station()
    activated_at = e.objectives[@gate].activated_at
    assert is_integer(activated_at)

    {e, out} = PublicEvent.tick(e, activated_at + 210_001, %{@gather => 3})
    assert e.objectives[@gate].status == :failed
    assert Enum.any?(transitions(out), &match?({:objective, @gate, :failed, _}, &1))

    # A goal that may fail does not fail the event, and the count can still be finished so that the
    # run moves on to the next station.
    assert e.status == :active
    assert e.objectives[@displays].status == :active

    {e, _} = examine_all(e)
    assert e.objectives[@displays].status == :succeeded
    # The lost gate is left failed: it is not credited a second time.
    assert e.objectives[@gate].status == :failed
  end

  defp transitions(out), do: for({:transition, t} <- out, do: t)

  # -- the station's script ---------------------------------------------------------------

  describe "the station's script on the client rows" do
    test "the bots are the client's five units of the AutoMania store" do
      assert Enum.sort(AutoMania.bots()) == Enum.sort([68_266, 72_461, 72_464, 72_468, 68_286])
      assert AutoMania.friendly_faction() == @friendly
      assert AutoMania.hostile_faction() == 218
      assert length(AutoMania.circuit()) >= 3
      assert AutoMania.roam_speed() > 0

      # The circuit is the floor the displays stand on: every point of it is within 20 m of the
      # displays' centre.
      displays = placed_any(@display_ids)
      n = length(displays)
      cx = Enum.sum(for(%{position: {x, _, _}} <- displays, do: x)) / n
      cz = Enum.sum(for(%{position: {_, _, z}} <- displays, do: z)) / n

      for {x, _y, z} <- AutoMania.circuit() do
        assert BezgelorWorld.Script.Context.distance({x, 0.0, z}, {cx, 0.0, cz}) < 20.0
      end

      assert n == length(@display_ids)
    end

    test "the script is bound to the mall's event" do
      assert %{type: :public_event, ids: [@event]} = AutoMania.__script__()
    end

    test "the bots are out for the display count and stand down after it" do
      {e, _} = PublicEvent.new(Data.template(@event), definition(), 0)
      {e, _} = PublicEvent.join(e, @player, 0)
      {e, _} = PublicEvent.tick(e, 1_000, %{@gather => 1})

      statuses = Map.new(e.objectives, fn {id, o} -> {id, o.status} end)
      assert AutoMania.raiding?(statuses), "the bots are not out for the count"

      {e, _} = examine_all(e)
      done = Map.new(e.objectives, fn {id, o} -> {id, o.status} end)
      refute AutoMania.raiding?(done), "the bots are still out after the count"
    end

    test "a gate that ran out takes the bots off the floor too" do
      e = at_the_station()
      activated_at = e.objectives[@gate].activated_at
      {e, _} = PublicEvent.tick(e, activated_at + 210_001, %{@gather => 1})

      statuses = Map.new(e.objectives, fn {id, o} -> {id, o.status} end)
      assert statuses[@gate] == :failed
      refute AutoMania.raiding?(statuses)
    end
  end

  # The instance's placement of these units (the display group stands in one spawn each).
  defp placed_any(ids), do: for(s <- spawns(), s.creature_id in ids, do: s)

  # -- the script's own hook ------------------------------------------------------------------

  describe "the script's tick" do
    test "the bots come off the mall's cast while the display count runs and stand down when it is done" do
      {actions, state} =
        AutoMania.on_timer(:tick, nil, ctx_with(%{@displays => :active, @gate => :active}, false))

      assert state == %{out?: true}
      for id <- AutoMania.bots(), do: assert({:set_faction, {:creature_id, id}, 218} in actions)
      # They walk the circuit while out, and the script looks again.
      assert Enum.count(actions, &match?({:patrol, {:creature_id, _}, _, _}, &1)) == 5
      assert {:timer, :tick, 1_000} in actions

      # The count is done: they stop, drop the fight and are the mall's again.
      {actions, state} =
        AutoMania.on_timer(
          :tick,
          nil,
          ctx_with(%{@displays => :succeeded, @gate => :succeeded}, true)
        )

      assert state == %{out?: false}
      for id <- AutoMania.bots(), do: assert({:set_faction, {:creature_id, id}, 219} in actions)
      assert Enum.count(actions, &match?({:stop, {:creature_id, _}}, &1)) == 5
      assert Enum.count(actions, &match?({:evade, {:creature_id, _}}, &1)) == 5

      # Each bot is left with a patrol of one point, which is the plain `BezgelorCore.AI` reads as no
      # patrol at all: the stop halts the leg under way, and without this the next idle tick starts
      # the circuit again. The zone test checks the result on the creatures themselves.
      for id <- AutoMania.bots() do
        assert Enum.any?(actions, &match?({:patrol, {:creature_id, ^id}, [_], _}, &1)),
               "bot #{id} is left with its four-point circuit"
      end

      # After the stop, so a halted leg is not restarted by the patrol.
      stop_at = Enum.find_index(actions, &match?({:stop, {:creature_id, _}}, &1))
      still_at = Enum.find_index(actions, &match?({:patrol, {:creature_id, _}, [_], _}, &1))
      assert stop_at < still_at
    end

    test "the run ending stands the bots down from the hook that unloads the script" do
      # The map script resets event 679 when the last player leaves, which unloads this one: the
      # unload does the same work as the station's own end, so no circuit outlives the script.
      actions = List.wrap(AutoMania.on_unload(ctx_with(%{@displays => :active}, true)))

      for id <- AutoMania.bots(), do: assert({:set_faction, {:creature_id, id}, 219} in actions)

      assert Enum.count(actions, &match?({:stop, {:creature_id, _}}, &1)) == 5
      assert Enum.count(actions, &match?({:evade, {:creature_id, _}}, &1)) == 5

      for id <- AutoMania.bots(),
          do: assert(Enum.any?(actions, &match?({:patrol, {:creature_id, ^id}, [_], _}, &1)))
    end

    test "a gate that ran out stands the bots down, a station that has not opened leaves them alone" do
      {actions, _state} =
        AutoMania.on_timer(:tick, nil, ctx_with(%{@displays => :active, @gate => :failed}, true))

      for id <- AutoMania.bots(), do: assert({:set_faction, {:creature_id, id}, 219} in actions)

      # The station is not open yet (the gather only): nothing to do, and the tick goes on.
      {actions, _state} = AutoMania.on_timer(:tick, nil, ctx_with(%{@gather => :active}, false))
      refute Enum.any?(actions, &match?({:set_faction, _, _}, &1))
      assert Enum.any?(actions, &match?({:timer, :tick, _}, &1))
    end

    # A zone state with the station at `statuses`, and the script's own state.
    defp ctx_with(statuses, out?) do
      objectives = Map.new(statuses, fn {id, status} -> {id, %{status: status}} end)
      event = %{objectives: objectives}

      zone = %{
        zone_id: @mall,
        instance_id: 1,
        public_events: %{events: %{@event => event}},
        player_info: %{},
        entities: %{},
        zone_creatures: %{},
        scripts: %{}
      }

      BezgelorWorld.Script.Context.new(
        zone,
        {:public_event, @event, AutoMania},
        @event,
        %{out?: out?},
        nil,
        %{},
        0
      )
    end
  end
end

defmodule BezgelorWorld.LiveEvents.WinterfestAutoManiaZoneTest do
  @moduledoc """
  The AutoMania station of Protostar Winterfest's SuperMall (public event 679) through the zone's
  own script runner: the store's bots in a real mall instance, the station opening on the display
  count, and what is left of the bots once the count is done.

  The hook tests in `WinterfestAutoManiaTest` read the actions `on_timer/3` returns; this one asks
  the zone what the actions did to the creatures. A stand-down that returns `{:stop, ...}` alone
  halts the leg under way but leaves the AI's circuit in place (`BezgelorCore.AI`: an idle creature
  with `patrol_enabled` starts its next segment), so the bots walk the store floor again a tick
  after the station ends. Only the creatures' own state shows that.

  The zone also drives the station's display step as one player meets it: the single player's pass
  over the six placed displays is the definition's six and the run walks on to the next step the drawn
  run plays after AutoMania, whichever station it drew next, with each display's press answered and
  its cast's client rows (the display's own RavelSignals) sent. The station's step is the run's own
  step, so the test plays the steps the run drew before it and lets the run open the display count
  and the Chua display together: a step is a group of the objectives it opens (4568 and 5102 here).
  What the client gives for the station, and what it leaves open, is in
  docs/design/designed-values.md, "The AutoMania station". The client gives the displays' activate
  spell with its sound/visual group and cast time, the target group it credits and its eighteen
  counts, and the Salesbots' hostile faction; it gives no bot placement for the mall, no reward
  amounts for the station, and nothing that orders the stations of the run. The six the definition
  counts is ours for a group of one to five.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.Scripts.Winterfest.AutoMania
  alias BezgelorWorld.Test.SpellPacketDecode

  @mall 3094
  @event 679
  @displays 4568
  @chua 5102
  @gate 4527
  @friendly 219
  @hostile 218

  # The store's six mount displays (TargetGroup 12429) and the store's floor: the gather marker the
  # displays stand around.
  @display_ids [68_507, 68_508, 68_509, 68_510, 68_511, 68_513]
  @store {581.6, -884.2, 446.1}

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_311,
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:public_event, [@event], AutoMania, nil},
        {:map, [@mall], BezgelorWorld.LiveEvents.WinterfestAutoManiaZoneTest.Steps, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  # One objective of the running run, as the zone's summary gives it.
  defp objective(zone, id) do
    case running(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp object_count(zone, id), do: objective(zone, id) && objective(zone, id).count

  # The first step the drawn run plays after the AutoMania station (its display step), or nil.
  defp next_step(zone) do
    sequence = running(zone).run.sequence

    index =
      Enum.find_index(sequence, fn step -> Enum.any?(step, &(&1 in [@displays, @chua])) end)

    case index do
      nil -> nil
      index -> sequence |> Enum.at(index + 1, []) |> List.first()
    end
  end

  # The mall's bots as the zone holds them (the AI, which a player's view does not carry).
  defp bots(zone) do
    {:ok, pid} = {:ok, GenServer.whereis({:via, Registry, {BezgelorWorld.ZoneRegistry, zone}})}

    for {_guid, c} <- :sys.get_state(pid).zone_creatures.creatures,
        c.entity.creature_id in AutoMania.bots(),
        do: c
  end

  # The station opens: the player stands in the store, and the run reaches AutoMania's display step.
  # The drawn run's own steps come first, in the order it drew them (the greeting, whatever station
  # came before AutoMania, then the store's gather): each is succeeded as a group would make it, so
  # the run opens the step the AutoMania station is made of, which is the display count 4568 with
  # the Chua display 5102 in one step.
  defp at_the_station(zone) do
    player =
      enter(zone, connection(), position: @store, character: [level: 20], health: 5_000_000)

    assert eventually(fn -> running(zone) != nil end, 10_000) ||
             flunk("the arrival did not start the run")

    play_steps_before_displays(zone)

    assert eventually(
             fn -> Enum.any?(bots(zone), & &1.ai.patrol_enabled) end,
             10_000
           ) || flunk("the bots did not come out for the display count")

    player
  end

  # Success the drawn run's steps up to, not including, AutoMania's own step, in the order the run
  # plays them and in full (a step a group of objectives, each one made to succeed): the run then
  # opens the step AutoMania is made of by itself, the display count 4568 with the Chua display 5102.
  # The display step is not opened by hand, which would open one of the two objectives of the step
  # and not the other; it is examined for real below.
  defp play_steps_before_displays(zone) do
    for step <- steps_before_displays(zone), id <- step, id not in [@displays, @chua] do
      assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, id}])

      assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, id)) end, 10_000) ||
               flunk("step #{id} before the display step is #{inspect(objective(zone, id))}")
    end

    _ = BezgelorWorld.Zone.Instance.info(zone)
    :ok
  end

  # The drawn run's steps before AutoMania's own step (the display count with the Chua display).
  defp steps_before_displays(zone) do
    zone
    |> running()
    |> Map.fetch!(:run)
    |> Map.fetch!(:sequence)
    |> Enum.take_while(&(@displays not in &1 and @chua not in &1))
  end

  test "the single player's pass over the six displays is the station, and the run goes on to the next step" do
    zone = zone()
    player = at_the_station(zone)

    # The store's five hostile bots fight the player here: the station is examined while they swing,
    # so the player is given health the fight cannot take (the zone recomputes a level 20 maximum).
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 5_000_000, max_health: 5_000_000})

    # The run stands at AutoMania's own step (`at_the_station/1` played what it drew before it): the
    # step is the definition's six, not the client's eighteen, and it opens with the Chua display.
    assert eventually(
             fn -> match?(%{required: 6, count: 0}, objective(zone, @displays)) end,
             10_000
           ) ||
             flunk("the display step is #{inspect(objective(zone, @displays))}")

    # Every display the step counts is one the mall's own data places: a unit placed nowhere could
    # not be examined, and the step would be impossible however the engine counted it.
    placed = for s <- Instances.spawns(Instances.for_world(@mall), :normal), do: s.creature_id

    for id <- @display_ids do
      assert id in placed, "the display #{id} the step counts stands nowhere in the mall"
    end

    # The displays as the instance places them around the store's floor, in the zone.
    displays =
      for id <- @display_ids,
          c <- creatures_of(zone, id, @store, 40.0),
          do: c.entity.guid

    assert length(displays) == 6, "the store holds #{length(displays)} of the six displays"

    # One player examines each of them once, through the zone's own activation path: each use counts
    # against the unit once for this player, and the six are the step. (The displays' activate spell
    # is a 500 ms cast, and a second press while one runs is refused.)
    for {unit, n} <- Enum.with_index(displays, 1) do
      press(zone, player, unit)

      assert eventually(
               fn -> object_count(zone, @displays) == n end,
               5_000
             ) || flunk("display #{n} did not count: #{inspect(objective(zone, @displays))}")
    end

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @displays)) end, 20_000) ||
             flunk("the display step is #{inspect(objective(zone, @displays))}")

    # The Chua display is the second objective of the same step, and the first display press credits
    # both: the step is done when both are.
    assert match?(%{status: :succeeded}, objective(zone, @chua))

    # The gate went in time, and the run walks on: the next step the drawn run plays after the
    # AutoMania station, whichever it drew it after.
    assert match?(%{status: :succeeded}, objective(zone, @gate))

    next_step = next_step(zone)
    assert next_step != nil, "the AutoMania station is not one of the run's steps"

    assert eventually(fn -> match?(%{status: :active}, objective(zone, next_step)) end, 10_000) ||
             flunk("the run did not go on: #{inspect(running(zone))}")

    assert script_errors(zone) == []
  end

  test "a display examined twice by the same player counts once, and the unit is spent for them" do
    zone = zone()
    player = at_the_station(zone)

    :ok = Instance.update_entity(zone, player, &%{&1 | health: 5_000_000, max_health: 5_000_000})

    assert eventually(
             fn -> match?(%{required: 6, count: 0}, objective(zone, @displays)) end,
             10_000
           ) ||
             flunk("the display step is #{inspect(objective(zone, @displays))}")

    [unit | _] =
      for id <- @display_ids, c <- creatures_of(zone, id, @store, 40.0), do: c.entity.guid

    # The first examination counts, as the single-player test's does.
    press(zone, player, unit)

    assert eventually(fn -> object_count(zone, @displays) == 1 end, 5_000) ||
             flunk("the display did not count: #{inspect(objective(zone, @displays))}")

    # The display is spent for this player (`Zone.Instance.unit_done?/4`): it is out of their view,
    # and a second press on it credits nothing, so the count stays at one.
    assert eventually(fn -> MapSet.member?(Instance.hidden_units(zone, player), unit) end, 5_000) ||
             flunk("the examined display is still in the player's view")

    press_again(zone, player, unit)

    assert object_count(zone, @displays) == 1,
           "a second press counted the display again: #{inspect(objective(zone, @displays))}"

    # The player's own record of the use is what holds it: the unit stays out of their view.
    assert MapSet.member?(Instance.hidden_units(zone, player), unit)
  end

  test "examining a display sends the client effects the display's own rows carry" do
    zone = zone()
    player = at_the_station(zone)

    # The client's rows for the displays' activate spell 77662, in the order it executes them: the
    # Activate (on the display), the SetBusy (on the display), two RavelSignals on the display and one
    # on the caster.
    rows = BezgelorData.Store.get_spell4_effects(77_662)
    assert Enum.map(rows, & &1.effectType) == [7, 107, 81, 81, 81]
    assert Enum.map(rows, & &1.targetFlags) == [2, 2, 2, 2, 1]
    on_display = for %{effectType: 81, targetFlags: 2, id: id} <- rows, do: id
    on_caster = for %{effectType: 81, targetFlags: 1, id: id} <- rows, do: id

    display = hd(creatures_of(zone, 68_513, @store, 40.0))
    unit = display.entity.guid
    Instance.activate_unit(zone, player, unit, :cast, 1)
    packets = collect_packets_for(3_000)

    # The unit's own presentation is the client's, from its Creature2 row: the examine animation and
    # sound (spell4VisualGroupIdActivateSpell 23517) played for the unit's own 500 ms
    # activateSpellCastTime. The player's press is answered with ServerSpellConfirmCast naming the
    # display, which binds the cast object the client made for the press and starts it with the
    # unit's overrides, so the client plays those from its own tables.
    {:ok, row} = BezgelorData.Store.get_creature_full(68_513)
    assert row.spell4VisualGroupIdActivateSpell == 23_517
    assert row.activateSpellCastTime == 500

    confirms =
      for {:server_spell_confirm_cast, data} <- packets,
          c = SpellPacketDecode.confirm(data),
          c.primary_target_id == unit,
          do: c

    assert confirms != [],
           "no ServerSpellConfirmCast of the display's activate spell on the display"

    # ServerSpellGo lists the rows the client acts on, on the unit each row's targetFlags names: every
    # RavelSignal the client data gives goes out (the client's own "Ravel" runtime,
    # `Spell.SupportEffects`), the two on the display and the one on the caster. The Activate row is the
    # server's own credit, and the SetBusy row the server's own state - the display is taken for this
    # player, `Spell.UnitEffects` - and the client data gives neither a sound, an animation or an effect
    # to play, so neither is listed.
    gos =
      packets
      |> Enum.filter(&match?({:server_spell_go, _}, &1))
      |> Enum.map(fn {:server_spell_go, data} -> SpellPacketDecode.go(data) end)

    # Every unit the cast's Go entries named, with the rows it listed, for the failure message.
    showed =
      for g <- gos, t <- g.targets, do: {t.unit_id, Enum.map(t.effects, & &1.spell4_effect_id)}

    go = Enum.find(gos, fn g -> Enum.any?(g.targets, &(&1.unit_id == unit)) end)

    assert go, "no ServerSpellGo to the display; the Go named #{inspect(showed)}"

    sent_to = fn id ->
      for(t <- go.targets, t.unit_id == id, e <- t.effects, do: e.spell4_effect_id)
    end

    sent = sent_to.(unit)
    assert Enum.sort(sent) == Enum.sort(on_display), "the display's Go carries #{inspect(sent)}"

    assert Enum.sort(sent_to.(player)) == Enum.sort(on_caster),
           "the caster's Go carries #{inspect(sent_to.(player))}"

    # The mark is the server's own, and it is set: another player cannot examine the display now.
    assert Instance.get_creature(zone, unit).busy
  end

  # A second press of a display the zone has already counted for this player: the cast still runs
  # (the client stops offering the unit through `hidden_units/2`, but a re-press is not refused), and
  # the zone credits nothing more for it. The Go entries the press's cast sends name it, so the second
  # cast has run when this returns.
  defp press_again(zone, guid, unit) do
    # The first press's own packets are all in by now; anything left is drained so that only the
    # second press's cast can answer below.
    collect_packets_for(1_000)
    Instance.activate_unit(zone, guid, unit, :cast, 2)

    cast_on_unit =
      for {:server_spell_go, data} <- collect_packets_for(2_000),
          go = SpellPacketDecode.go(data),
          Enum.any?(go.targets, &(&1.unit_id == unit)),
          do: go

    assert cast_on_unit != [], "the second press cast nothing on the display"
  end

  # A player pressing a display through ClientActivateUnitCast. The display's activate spell is a
  # plain cast (castMethod 0) with the unit's own 500 ms activateSpellCastTime, so the press needs no
  # client-side interaction answered. The player is answered with ServerSpellConfirmCast, which binds
  # the cast object its client made for the press to the server's own cast id (the 32 bits
  # ServerSpellStart carries first, to everyone but the caster); its absence is the failure.
  defp press(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    assert_receive {:sent, :server_spell_confirm_cast, data, verdict},
                   2_000,
                   "no ServerSpellConfirmCast for display #{unit}"

    assert verdict == :ok, "the client rejects the display's cast: #{inspect(verdict)}"
    assert SpellPacketDecode.confirm(data).primary_target_id == unit
  end

  test "a bot in a fight at stand-down ends idle, with no target, on the mall's faction" do
    zone = zone()
    player = at_the_station(zone)

    # A Salesbot is out and fighting the player when the station is over.
    assert eventually(
             fn ->
               found = bots(zone)
               length(found) == 5 and Enum.all?(found, &(&1.entity.faction == @hostile))
             end,
             10_000
           ) || flunk("the bots did not come out: #{inspect(bots(zone))}")

    salesbot = Enum.find(bots(zone), &(&1.entity.creature_id in (AutoMania.bots() -- [68_286])))
    bot = salesbot.entity.guid

    # The player hits it: the bot turns on them and holds them in its threat list.
    damage(zone, bot, player, 500)

    assert eventually(
             fn ->
               case Instance.get_creature(zone, bot) do
                 %{ai: %{state: :combat, target_guid: target}} -> target == player
                 _ -> false
               end
             end,
             10_000
           ) ||
             flunk(
               "the Salesbot is not in the fight: #{inspect(Instance.get_creature(zone, bot))}"
             )

    # The station ends: the bot drops the fight and stands on the mall's faction, idle, with no target.
    assert :ok =
             activity(zone, {:advance, @event, @displays, objective(zone, @displays).required})

    assert eventually(
             fn ->
               case Instance.get_creature(zone, bot) do
                 %{ai: ai} = c ->
                   ai.state == :idle and ai.target_guid == nil and c.entity.faction == @friendly and
                     ai.threat_table == %{}

                 _ ->
                   false
               end
             end,
             10_000
           ) || flunk("the Salesbot is #{inspect(Instance.get_creature(zone, bot))}")
  end

  test "the bots walk the store while the station runs and are stood down when it is over" do
    zone = zone()
    at_the_station(zone)

    # Out for the count: the client's hostile faction and the circuit (four points, so the AI
    # patrols rather than wanders).
    assert eventually(
             fn ->
               found = bots(zone)

               length(found) == 5 and
                 Enum.all?(found, &(&1.entity.faction == @hostile)) and
                 Enum.all?(found, &(&1.ai.patrol_enabled and length(&1.ai.patrol_waypoints) == 4))
             end,
             10_000
           ) || flunk("the bots are #{inspect(bots(zone))}")

    # The count is done: the bots come off the floor and stay off it.
    assert :ok = activity(zone, {:advance, @event, @displays, 18})

    assert eventually(
             fn ->
               found = bots(zone)
               length(found) == 5 and Enum.all?(found, &(&1.entity.faction == @friendly))
             end,
             10_000
           ) || flunk("the bots stand on #{inspect(Enum.map(bots(zone), & &1.entity.faction))}")

    # A stand-down that only halts the leg under way leaves the circuit in the AI, and the next
    # idle tick puts the bot back on it: after a few ticks none may be walking it.
    Process.sleep(4_000)
    found = bots(zone)

    assert length(found) == 5
    assert Enum.all?(found, &(&1.ai.patrol_enabled == false)), "a bot is still on the circuit"

    assert Enum.all?(
             found,
             &(&1.ai.patrol_waypoints == [] or length(&1.ai.patrol_waypoints) <= 1)
           )

    refute Enum.any?(found, &(&1.ai.state in [:patrol, :wandering])), "a bot walks on"
    assert Enum.all?(found, &(&1.ai.state == :idle))

    # The halt is its home from then on (what a reset walks it back to), so a run that starts
    # again finds it in the store where it stood, not at the place the instance spawned it.
    for c <- found, do: assert(c.ai.spawn_position == c.entity.position)
  end

  test "the run ending leaves the bots off their circuit, whatever state they were in" do
    zone = zone()
    at_the_station(zone)

    assert eventually(
             fn ->
               Enum.all?(bots(zone), &(&1.ai.patrol_enabled and &1.entity.faction == @hostile))
             end,
             10_000
           ) || flunk("the bots did not come out for the display count")

    # The last player leaves: the map script resets event 679, which unloads the station's script.
    assert :ok = activity(zone, {:stop, @event, :reset})

    assert eventually(
             fn ->
               found = bots(zone)
               length(found) == 5 and Enum.all?(found, &(&1.entity.faction == @friendly))
             end,
             10_000
           ) || flunk("the bots stand on #{inspect(Enum.map(bots(zone), & &1.entity.faction))}")

    # The circuit went with the script: nothing is left to walk once the station is unloaded.
    Process.sleep(2_000)
    found = bots(zone)
    assert Enum.all?(found, &(&1.ai.patrol_enabled == false)), "a bot is still on the circuit"
    refute Enum.any?(found, &(&1.ai.state in [:patrol, :wandering])), "a bot walks on"
    for c <- found, do: assert(c.ai.spawn_position == c.entity.position)
  end
end
