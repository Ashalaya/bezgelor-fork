defmodule BezgelorWorld.LiveEvents.MallRunFlowTest do
  @moduledoc """
  The SuperMall's run in a real zone instance: arriving in the mall starts public event 679 with the
  greeter step, the greeting completes by gathering at the greeter's marker as the definition says,
  Phineas Rotostar's welcome (`BezgelorWorld.Cinematic.ProtostarHolidayIntro`) plays once on arrival,
  and leaving through the Mall Exit Portal ends the run so that a second entry starts a fresh one.

  The map script is `BezgelorWorld.Scripts.ProtostarWinterfestMapScript` (use `start_zone/1` with it: the
  registry binds it to world 3094, which each test states explicitly so the world's own spawns load).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorData.Instances
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @event 679

  # The greeter step of the run, and the marker at which it gathers.
  @greeter 4388
  @greeter_marker 49_197
  # The step after the greeting: the first station of the mall.
  @first_station 4574

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_301,
      scripts: [{:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil}],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp event(zone), do: public_events(zone)[@event]

  defp objective(zone, id) do
    case event(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp lively_creatures(zone) do
    {:ok, pid} = {:ok, GenServer.whereis({:via, Registry, {BezgelorWorld.ZoneRegistry, zone}})}

    for {_guid, c} <- :sys.get_state(pid).zone_creatures.creatures, c.ai.state != :dead do
      c.entity.creature_id
    end
  end

  test "every unit main's mall places, and every unit the run counts, stands in the zone" do
    zone = zone()
    ids = MapSet.new(lively_creatures(zone))
    placed = Instances.spawns(Instances.for_world(@mall), :normal)

    for spawn <- placed, do: assert(spawn.creature_id in ids, "creature #{spawn.creature_id}")

    definition = BezgelorWorld.PublicEvent.Definitions.get(@event)

    relied =
      Enum.uniq(
        Enum.flat_map(definition.credit, fn {_o, c} -> c.kill ++ c.activate end) ++
          Enum.flat_map(definition.abilities, fn {_o, a} -> a.creatures end)
      )

    assert relied != []
    for id <- relied, do: assert(id in ids, "creature #{id}")
  end

  test "arriving starts the run at the greeter and plays Phineas' welcome once" do
    zone = zone()
    # Nobody there yet: no event, and the greeter stands.
    assert event(zone) == nil

    conn = connection()
    enter(zone, conn, position: wl(47_085), character: [level: 20])

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000) ||
             flunk("the run did not start: #{inspect(event(zone))}")

    assert %{count: 0, required: 1} = objective(zone, @greeter)

    # The welcome cinematic plays on the way in: one Notify, complete.
    assert_receive {:sent, :server_cinematic_notify, <<_::32, duration::little-32, _::binary>>, :ok}, 5_000
    assert duration > 30_000
    assert_receive {:sent, :server_cinematic_complete, _, :ok}, 5_000

    # Entering again does not play it a second time for the same player.
    _ = Instance.info(zone)
    refute_received {:sent, :server_cinematic_notify, _, _}

    assert script_errors(zone) == []
  end

  test "the greeting completes by gathering at the greeter's marker" do
    zone = zone()
    conn = connection()
    player = enter(zone, conn, position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    # Out of the area, the step stays open.
    move(zone, player, wl(49_320))
    _ = Instance.info(zone)
    assert %{status: :active, count: 0} = objective(zone, @greeter)

    # At the greeter's marker, the group is gathered and the next step opens.
    move(zone, player, wl(@greeter_marker))
    _ = Instance.info(zone)

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @greeter)) end, 5_000) ||
             flunk("the greeting did not complete: #{inspect(objective(zone, @greeter))}")

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @first_station)) end, 5_000) ||
             flunk("the first station did not open: #{inspect(event(zone))}")

    assert script_errors(zone) == []
  end

  test "leaving through the Mall Exit Portal ends the run, and a second entry starts a fresh one" do
    zone = zone()
    conn = connection()
    player = enter(zone, conn, position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    move(zone, player, wl(@greeter_marker))
    _ = Instance.info(zone)
    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @greeter)) end, 5_000)

    assert event(zone).status == :active
    assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(68_926)

    # The player leaves the zone the way the exit portal does (the connection's `exit_instance/1`).
    assert {:ok, _entity} = Instance.leave(zone, player)
    _ = Instance.info(zone)

    assert eventually(fn -> event(zone) == nil end, 5_000) ||
             flunk("the run outlived its players: #{inspect(event(zone))}")

    # A new arrival starts it again at the greeter, with nothing carried over.
    conn = connection()
    enter(zone, conn, position: wl(47_085), character: [level: 20])

    assert eventually(fn -> match?(%{status: :active, count: 0}, objective(zone, @greeter)) end, 5_000) ||
             flunk("the second run did not start: #{inspect(event(zone))}")

    assert %{status: :inactive} = objective(zone, @first_station)
    assert script_errors(zone) == []
  end
end
