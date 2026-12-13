defmodule BezgelorWorld.Shiphand.FragmentZeroSyrusTest do
  @moduledoc """
  They Came from Fragment Zero!: "Search Crewmate Syrus's corpse inside the Biomatics Chamber" (objective 4432,
  ActivateTargetGroup, TargetGroup 12264 = Creature2 67931) is done by using the corpse, as the client does: the
  interact key on the unit sends ClientActivateUnitCast, the server casts the unit's activate spell (1817, 2 s,
  activateSpellMaxRange 2.0) and the cast's success credits the objective.

  Report 2301: a level 6 player 1 m from Syrus in the Biomatics Chamber could not interact with him.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.FragmentZero

  @event 680
  @syrus 67_931
  # Report 2301: where the player stood.
  @report_position {10_474.5, -841.8, -6_171.8}

  defp zone, do: shiphand_zone(FragmentZero, FragmentZero.Event, @event)

  # The run up to the Biomatics Chamber, the earlier steps advanced (not what is tested here).
  defp to_the_biomatics_chamber do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(48_725), character: [level: 6])
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)

    for {id, n} <- [{4397, 1}, {4422, 1}, {4425, 8}, {4426, 1}, {4421, 1}],
        do: advance(zone, @event, id, n)

    await_status(zone, @event, 4423, :active)
    for id <- [4423, 4449, 4450, 4424, 4427], do: advance(zone, @event, id)

    await_status(zone, @event, 4429, :active)
    assert eventually(fn -> count_of(zone, @syrus) == 1 end, 10_000)
    move(zone, player, wl(48_712))
    await_status(zone, @event, 4420, :active)
    move(zone, player, wl(48_732))
    await_status(zone, @event, 4417, :active)
    {zone, player}
  end

  defp syrus(zone) do
    [unit] = creatures_of(zone, @syrus, @report_position, 50.0)
    unit.entity.guid
  end

  describe "report 2301: Crewmate Syrus's corpse" do
    test "the interact key on the corpse, from where the player stood, does the search (4432)" do
      {zone, player} = to_the_biomatics_chamber()
      assert %{status: :active, count: 0} = objective(zone, @event, 4432)

      move(zone, player, @report_position)
      Process.sleep(200)
      flush()

      Instance.activate_unit(zone, player, syrus(zone), :cast, 1)
      await_spell_start(1817)
      await_status(zone, @event, 4432, :succeeded, 5_000)
    end

    test "with Project \"Matron\" dead first, as the group usually does, the search still counts" do
      {zone, player} = to_the_biomatics_chamber()
      assert eventually(fn -> alive_of(zone, 69_088) == 1 end, 3_000)
      kill_all(zone, [69_088])
      await_status(zone, @event, 4417, :succeeded)

      move(zone, player, @report_position)
      Process.sleep(200)
      flush()

      Instance.activate_unit(zone, player, syrus(zone), :cast, 1)
      await_status(zone, @event, 4432, :succeeded, 5_000)
    end
  end
end
