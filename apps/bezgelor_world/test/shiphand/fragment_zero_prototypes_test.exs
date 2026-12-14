defmodule BezgelorWorld.Shiphand.FragmentZeroPrototypesTest do
  @moduledoc """
  They Came from Fragment Zero!: Prototypes Alpha, Beta and Delta (67526, 67527, 67528) killed before their
  objectives (4423, 4449, 4450) open (reports 1720, 1859, 1991). The prototypes stand from the airlock step (4426, phase
  3) on, and their objectives open only after "Search inside the Incubation Complex" (4421). A group that killed them on
  the way in found the kill step open later with nothing left to kill, and the expedition could not be finished.

  The run here takes the normal path: the client reports the Incubation Complex as it walks in (ClientZoneChange) and
  the prototypes die while the airlock step is still open, the earliest a group can reach them.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.FragmentZero

  @event 680
  @incubation_complex 4625
  @prototypes [4423, 4449, 4450]
  @prototype_creatures [67_526, 67_527, 67_528]

  defp zone, do: shiphand_zone(FragmentZero, FragmentZero.Event, @event)

  # The first search, the friendly Skeech and the ambush (advanced: not what is tested here), up to the airlock step.
  defp to_the_airlock_step(id) do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(48_725), id: id)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)

    for oid <- [4397, 4422, 4425], do: advance(zone, @event, oid, 8)
    await_status(zone, @event, 4426, :active)

    assert eventually(
             fn -> Enum.all?(@prototype_creatures, &(count_of(zone, &1) == 1)) end,
             10_000
           )

    {zone, player}
  end

  test "prototypes killed while the airlock step is open count when their step opens" do
    {zone, player} = to_the_airlock_step(7_741)

    kill_all(zone, @prototype_creatures)

    for oid <- [4421 | @prototypes],
        do: assert(%{status: :inactive} = objective(zone, @event, oid))

    # In through the airlock as a player walks it: the zone is reported, the airlock marker does 4426.
    move(zone, player, wl(48_521))
    Instance.zone_entered(zone, player, @incubation_complex)
    move(zone, player, wl(48_711))
    await_status(zone, @event, 4426, :succeeded)

    # On toward the prototypes' room, never back past 48521: the search is done and the three kill steps with it.
    move(zone, player, {9_640.0, -767.6, -6_100.0})
    await_status(zone, @event, 4421, :succeeded, 5_000)
    for oid <- @prototypes, do: await_status(zone, @event, oid, :succeeded, 5_000)
  end

  test "prototypes killed after the airlock, with the search still open, count when it is done" do
    {zone, player} = to_the_airlock_step(7_742)

    # A client that has not reported the Incubation Complex: the search stays open until the marker 48521.
    move(zone, player, wl(48_711))
    await_status(zone, @event, 4426, :succeeded)
    await_status(zone, @event, 4421, :active)
    kill_all(zone, @prototype_creatures)
    for oid <- @prototypes, do: assert(%{status: :inactive} = objective(zone, @event, oid))

    Instance.zone_entered(zone, player, @incubation_complex)
    await_status(zone, @event, 4421, :succeeded, 5_000)
    for oid <- @prototypes, do: await_status(zone, @event, oid, :succeeded, 5_000)
  end
end
