defmodule BezgelorWorld.Shiphand.SoloWakeTest do
  @moduledoc """
  A player alone in an expedition who dies and wakes at the Holo-Crypt, or loses the connection and
  comes back, finds the event as it was. The wake is a world change into the same instance
  (`BezgelorWorld.Zone.DeathHooks`): the zone sees its last player leave and enter again.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.FragmentZero

  @event 680
  @skeech [67_516, 67_518, 67_519, 67_520]

  # Alone in Fragment Zero, with three of the twenty Skeech (objective 4416) counted.
  defp started do
    zone = shiphand_zone(FragmentZero, FragmentZero.Event, @event)
    conn = connection()
    player = enter_sturdy(zone, conn, position: wl(48_725), id: 7_701)
    assert eventually(fn -> event(zone, @event) end, 3_000)
    for _ <- 1..4, do: trigger(zone, "FragmentZero", :on_timer, [{:wave, "hordes"}, nil])
    assert eventually(fn -> length(skeech(zone)) == 12 end, 5_000)

    for n <- 1..3 do
      [c | _] = skeech(zone)
      damage(zone, c.entity.guid, player_guid(), 100_000_000)
      assert eventually(fn -> objective(zone, @event, 4416).count == n end, 5_000)
    end

    {zone, conn, player}
  end

  defp skeech(zone) do
    for id <- @skeech,
        c <- creatures_of(zone, id, {0.0, 0.0, 0.0}, 100_000.0),
        c.ai.state != :dead,
        do: c
  end

  defp progress(zone) do
    for o <- event(zone, @event).objective_states, do: {o.id, o.status, o.count}
  end

  defp comes_back(zone, player, before) do
    assert event(zone, @event), "the event ended when its only player was out"
    assert progress(zone) == before, "the event did not keep its progress"

    assert ^player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
    assert eventually(fn -> event(zone, @event).members == 1 end, 5_000)
    assert progress(zone) == before, "the event did not keep its progress"

    # What the player does next counts.
    [c | _] = skeech(zone)
    damage(zone, c.entity.guid, player_guid(), 100_000_000)
    assert eventually(fn -> objective(zone, @event, 4416).count == 4 end, 5_000)
    assert script_errors(zone) == []
  end

  test "a player alone who dies and wakes at the Holo-Crypt" do
    {zone, _conn, player} = started()
    before = progress(zone)
    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player, true)
    comes_back(zone, player, before)
  end

  test "a player alone who loses the connection" do
    {zone, conn, player} = started()
    before = progress(zone)
    Process.unlink(conn)
    Process.exit(conn, :kill)

    assert eventually(
             fn -> event(zone, @event) == nil or event(zone, @event).members == 0 end,
             5_000
           )

    comes_back(zone, player, before)
  end
end
