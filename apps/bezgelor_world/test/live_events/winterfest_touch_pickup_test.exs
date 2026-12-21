defmodule BezgelorWorld.LiveEvents.WinterfestTouchPickupTest do
  @moduledoc """
  A unit taken by touch (`BezgelorWorld.Zone.PassThrough.taken_by_touch?/1`) in a real zone, the Golden
  Plushie (68341) of the SuperMall's Bargain Basement: a shopper whose movement crosses it takes it, for
  every shopper, and only while the plushies' count (4485) is open. The trigger is a sphere about the
  unit, not a column, so a plushie 4 m above or below the shopper's path is not taken.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it;
  # the Bargain Basement (4609) is closed in the run unless it is among the stations the run finished.
  setup do
    BezgelorWorld.SuperMallOpen.open()
    original = BezgelorWorld.OpenStation.open([4609])
    on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)
    :ok
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @mall 3094
  @event 679
  @entry 47_085
  @greeter 4388
  @greeter_marker 49_197
  @gather 4609
  @gather_marker 49_199
  @plushies 4485
  @plushie 68_341

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_700,
      public_events: [Stations.with_finished(Stations.definition(), [@gather])],
      scripts:
        Stations.zone_scripts([
          {:map, [@mall], BezgelorWorld.Scripts.Winterfest.BargainBasement, nil}
        ]),
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp objective(zone, id) do
    running = zone |> activity(:public_events) |> Map.get(:running) |> Enum.find(&(&1.id == @event))

    case running do
      nil -> %{status: nil, count: nil}
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp await_status(zone, id, status) do
    eventually(fn -> objective(zone, id).status == status end, 8_000) ||
      flunk("objective #{id} is #{inspect(objective(zone, id))}, not #{status}")
  end

  defp shopper(zone) do
    id = 977_000_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])
  end

  # Every shopper stands in the greeter's marker, then in the gather's.
  defp open_the_count(zone, players) do
    players = List.wrap(players)
    await_status(zone, @greeter, :active)
    for player <- players, do: move(zone, player, wl(@greeter_marker))
    await_status(zone, @gather, :active)
    for player <- players, do: move(zone, player, wl(@gather_marker))
    await_status(zone, @plushies, :active)
  end

  defp plushies(zone), do: creatures_of(zone, @plushie, {0.0, 0.0, 0.0}, 100_000.0)

  defp standing(zone), do: Enum.count(plushies(zone), &(not Map.get(&1, :despawned, false)))

  defp first_plushie(zone), do: hd(plushies(zone)).entity.position

  defp above({x, y, z}, dy), do: {x, y + dy, z}

  test "a shopper who runs through a plushie takes it, and it is gone for the other shopper" do
    zone = zone()
    one = shopper(zone)
    two = shopper(zone)
    open_the_count(zone, [one, two])
    assert standing(zone) == 40

    at = first_plushie(zone)
    move(zone, one, above(at, 0.0))
    assert eventually(fn -> objective(zone, @plushies).count == 1 end, 3_000), "no count"
    assert standing(zone) == 39, "the plushie stands after it was taken"

    # The other shopper runs through the very spot: nothing is left to take.
    move(zone, two, above(at, 0.0))
    _ = Instance.info(zone)
    assert objective(zone, @plushies).count == 1, "one plushie counted twice"
  end

  test "the trigger is a sphere: a plushie 4 m above the path is not taken" do
    zone = zone()
    player = shopper(zone)
    open_the_count(zone, player)
    at = first_plushie(zone)

    move(zone, player, above(at, 4.0))
    _ = Instance.info(zone)
    assert objective(zone, @plushies).count == 0
    assert standing(zone) == 40

    # And from there the segment down through it does.
    move(zone, player, at)
    assert eventually(fn -> objective(zone, @plushies).count == 1 end, 3_000)
  end

  test "before the count is open a touch takes nothing, and the plushie stays" do
    zone = zone()
    player = shopper(zone)
    at = first_plushie(zone)

    move(zone, player, at)
    _ = Instance.info(zone)
    assert standing(zone) == 40, "a shopper ate a plushie before the count was open"

    open_the_count(zone, player)
    assert objective(zone, @plushies).count == 0
    move(zone, player, at)
    assert eventually(fn -> objective(zone, @plushies).count == 1 end, 3_000)
  end

  test "a press of a plushie counts for nothing: it has no key, a touch is the only way" do
    zone = zone()
    one = shopper(zone)
    two = shopper(zone)
    open_the_count(zone, [one, two])
    [first | _] = plushies(zone)

    Instance.activate_unit(zone, one, first.entity.guid, :plain)
    Instance.activate_unit(zone, two, first.entity.guid, :plain)
    Instance.activate_unit(zone, two, first.entity.guid, :cast)
    _ = Instance.info(zone)

    assert objective(zone, @plushies).count == 0, "a press counted"
    assert standing(zone) == 40, "a press took a plushie"

    # And the touch still takes it, once.
    move(zone, one, first.entity.position)
    assert eventually(fn -> objective(zone, @plushies).count == 1 end, 3_000)
  end
end
