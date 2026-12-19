defmodule BezgelorWorld.Dbg8Test do
  use BezgelorWorld.ScriptCase, async: false
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.PublicEvent.Definitions
  test "dbg" do
    LiveEvents.override("winterfest", :on)
    d = Definitions.get(733)
    d = %{d | start: %{d.start | initial_delay_ms: 0, interval_ms: 3_600_000}}
    zone = start_zone(public_events: [d], scripts: [{:creature, [70852, 70853], BezgelorWorld.Scripts.SnowtronSmash, nil}])
    pid = GenServer.whereis({:via, Registry, {BezgelorWorld.ZoneRegistry, zone}})
    player = enter(zone, connection(), position: {elem(d.anchor,0)+3, elem(d.anchor,1), elem(d.anchor,2)+3}, health: 100_000_000)
    await_packet(:server_public_event_start, 5_000)
    Process.sleep(2500)
    u = creatures_of(zone, 70852, d.anchor, 40.0)
    IO.inspect(hd(u).entity.health, label: "h0")
    IO.inspect(BezgelorWorld.Scripts.SnowtronSmash.health(1), label: "max")
    for _ <- 1..60 do
      damage(zone, hd(u).entity.guid, player, 1_000)
    end
    Process.sleep(2500)
    IO.inspect(public_events(zone) |> Map.get(733) |> Map.take([:status, :units]), label: "pe")
    IO.inspect(public_events(zone) |> Map.get(733) |> Map.get(:objectives), label: "obj")
    IO.inspect(BezgelorWorld.Zone.Scripts.errors(:sys.get_state(pid).scripts), label: "errors")
  end
end
