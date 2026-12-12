defmodule BezgelorWorld.Shiphand.TheGauntletTest do
  @moduledoc """
  The Gauntlet in a real zone instance (ScriptCase), every packet checked by the client oracle when it is available: Pilot
  Taboro and the flight to the Proving Ground, the Bash Brothers, the electrified room, the Handler, the Swarm Pit, the Chamber
  of Choices, Faction Friction, the Main Event's three rounds and the judges in the Safe Zone, who end the mission.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.TheGauntlet

  @event 446

  defp zone, do: shiphand_zone(TheGauntlet, TheGauntlet.Event, @event)

  test "from the shuttle to the judges: three rounds in the Main Event; gold with every optional objective" do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(38_838), id: 7_701)
    flush()

    assert eventually(fn -> event(zone, @event) end, 3_000)
    for id <- [1951, 1957, 2001, 4707], do: assert(%{status: :active} = objective(zone, @event, id))
    assert %{status: :active} = objective(zone, @event, 1821)
    refute match?(%{status: :active}, objective(zone, @event, 1818))

    # Pilot Taboro (1821, the client's start flag), then everyone into the airlock (1818); the flight to the Proving Ground (phase 1).
    advance(zone, @event, 1821)
    await_status(zone, @event, 1818, :active)
    move(zone, player, wl(38_909))
    await_status(zone, @event, 1818, :succeeded)
    proving = await_teleport()
    assert_in_delta elem(proving.position, 2), elem(wl(38_910), 2), 1.0
    move(zone, player, proving.position)
    await_status(zone, @event, 1819, :succeeded)

    # The Bash Brothers, the electrified room (three switches), the Handler and his pets.
    assert eventually(fn -> count_of(zone, 48_454) == 1 and count_of(zone, 48_458) == 1 end, 10_000)
    kill_all(zone, [48_454, 48_458])
    await_status(zone, @event, 1822, :succeeded)
    await_status(zone, @event, 1837, :active)
    assert eventually(fn -> count_of(zone, 48_682) + count_of(zone, 48_683) + count_of(zone, 48_684) == 3 end, 10_000)
    advance(zone, @event, 1837, 3)
    await_status(zone, @event, 1834, :active)
    assert eventually(fn -> count_of(zone, 48_516) == 1 end, 10_000)
    kill_all(zone, [48_516, 48_518, 48_519])
    await_status(zone, @event, 1834, :succeeded)

    # The Swarm Pit: its waves (each led by one kind), the Chamber of Choices.
    move(zone, player, wl(39_001))
    await_status(zone, @event, 1842, :succeeded)
    await_status(zone, @event, 1854, :active)
    assert eventually(fn -> count_of(zone, 48_461) + count_of(zone, 48_765) + count_of(zone, 48_793) == 3 end, 10_000)
    kill_all(zone, [48_461, 48_765, 48_793])
    await_status(zone, @event, 1854, :succeeded)
    move(zone, player, wl(39_559))
    await_status(zone, @event, 1977, :succeeded)
    assert eventually(fn -> count_of(zone, 49_218) == 1 end, 10_000)
    advance(zone, @event, 2001)

    # Faction Friction: the opposing faction's team.
    move(zone, player, wl(38_893))
    await_status(zone, @event, 1857, :succeeded)
    await_status(zone, @event, 1835, :active)
    assert eventually(fn -> count_of(zone, 48_689) == 1 and count_of(zone, 48_721) == 1 end, 10_000)
    kill_all(zone, [48_689, 48_695, 48_697])
    await_status(zone, @event, 1835, :succeeded)

    # The Main Event: the Goon Squad, Slice and Dice, the Shock King.
    move(zone, player, wl(39_109))
    await_status(zone, @event, 1858, :succeeded)
    await_status(zone, @event, 1869, :active)
    assert eventually(fn -> count_of(zone, 48_588) == 1 and count_of(zone, 48_557) == 0 end, 10_000)
    kill_all(zone, [48_588, 48_589, 48_591])
    await_status(zone, @event, 1869, :succeeded)
    assert eventually(fn -> count_of(zone, 48_557) == 1 and count_of(zone, 48_558) == 1 end, 10_000)
    kill_all(zone, [48_557, 48_558])
    await_status(zone, @event, 1871, :succeeded)
    assert eventually(fn -> count_of(zone, 48_554) == 1 end, 10_000)
    kill_all(zone, [48_554])
    await_status(zone, @event, 1874, :succeeded)

    # The optional objectives, then the judges in the Safe Zone.
    advance(zone, @event, 1951, 3)
    await_status(zone, @event, 1951, :succeeded)
    advance(zone, @event, 1957, 10)
    await_status(zone, @event, 1914, :active)
    advance(zone, @event, 1914)
    assert eventually(fn -> match?(%{status: :success}, event(zone, @event)) end, 10_000)
    assert event(zone, @event).medals == %{7_701 => 3}
    assert_action(zone, {:match, :finish, :success})
    assert_packets_accepted()
  end
end
