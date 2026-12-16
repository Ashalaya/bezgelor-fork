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
  # WorldZone 4622 "Biomatics Chamber", the parent of its rooms 4626-4631.
  @biomatics_chamber 4622
  # Report 2301: where the player stood.
  @report_position {10_474.5, -841.8, -6_171.8}

  defp zone, do: shiphand_zone(FragmentZero, FragmentZero.Event, @event)

  # The run up to the Biomatics Chamber's airlock (4429 done at 48712, 4420 open), the earlier steps advanced (not what is
  # tested here).
  defp to_the_chamber_airlock do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(48_725), character: [level: 6])
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)

    for id <- [4397, 4422, 4425], do: advance(zone, @event, id, 8)
    await_status(zone, @event, 4426, :active)
    move(zone, player, wl(48_711))
    await_status(zone, @event, 4426, :succeeded)
    move(zone, player, wl(48_521))
    await_status(zone, @event, 4421, :succeeded)
    for id <- [4423, 4449, 4450, 4424], do: advance(zone, @event, id)
    await_status(zone, @event, 4427, :active)
    move(zone, player, wl(48_717))
    await_status(zone, @event, 4427, :succeeded)

    await_status(zone, @event, 4429, :active)
    assert eventually(fn -> count_of(zone, @syrus) == 1 end, 10_000)
    move(zone, player, wl(48_712))
    await_status(zone, @event, 4420, :active)
    {zone, player}
  end

  # ... and on over the marker of the search (48732): 4420 done, Project "Matron" (4417) and the corpse (4432) open.
  defp to_the_biomatics_chamber do
    {zone, player} = to_the_chamber_airlock()
    move(zone, player, wl(48_732))
    await_status(zone, @event, 4417, :active)
    {zone, player}
  end

  defp syrus(zone) do
    [unit] = creatures_of(zone, @syrus, @report_position, 50.0)
    unit.entity.guid
  end

  # The activate spell's start, or the cast results and the opcodes that came instead. The packets of the next 1.5 s, not
  # until the zone is quiet: the Biomatics Chamber's two defence beams (Spell4 78327) send ServerSpellGo every 250 ms.
  defp assert_cast_started do
    packets = collect_packets_for(1_500)
    results = for {:server_spell_cast_result, data} <- packets, do: Base.encode16(data)

    # (the caster's own client is sent ServerSpellConfirmCast for its press, the others ServerSpellStart)
    assert Enum.any?(packets, &match?({:server_spell_confirm_cast, _}, &1)),
           "no ServerSpellConfirmCast; cast results #{inspect(results)}; opcodes #{inspect(packets |> Enum.map(&elem(&1, 0)) |> Enum.frequencies())}"
  end

  describe "report 2301: Crewmate Syrus's corpse" do
    test "the interact key on the corpse, from where the player stood, does the search (4432)" do
      {zone, player} = to_the_biomatics_chamber()
      assert %{status: :active, count: 0} = objective(zone, @event, 4432)

      move(zone, player, @report_position)
      Process.sleep(200)
      flush()

      Instance.activate_unit(zone, player, syrus(zone), :cast, 1)
      assert_cast_started()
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

    test "inside the Biomatics Chamber, as the client reports it, away from the marker of the search: the corpse opens" do
      {zone, player} = to_the_chamber_airlock()

      # Through the chamber's rooms as the client reports them (the airlock 4630 first), to the last one, then along its
      # south side to Syrus: never within the marker's 5 m (48732, at the last room's door, 72 m from Syrus).
      for {world_zone, wl} <- [{4630, 49_340}, {4627, 49_355}, {4628, 49_349}, {4629, 49_356}] do
        Instance.zone_entered(zone, player, world_zone)
        move(zone, player, wl(wl))
        Process.sleep(1_200)
      end

      move(zone, player, @report_position)
      await_status(zone, @event, 4420, :succeeded, 5_000)
      await_status(zone, @event, 4432, :active)
      Process.sleep(200)
      flush()

      Instance.activate_unit(zone, player, syrus(zone), :cast, 1)
      await_status(zone, @event, 4432, :succeeded, 5_000)
    end

    test "the search counts in any room of the Biomatics Chamber: they are all WorldZone 4622's" do
      d = BezgelorWorld.PublicEvent.Definitions.get(@event)
      assert d.enter_zones[4420] == @biomatics_chamber

      for room <- [4626, 4627, 4628, 4629, 4630, 4631] do
        assert {:ok, %{parent_zone_id: @biomatics_chamber}} = BezgelorData.get_zone(room)
      end
    end

    test "control: before the step opens, being inside the Biomatics Chamber does nothing" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), character: [level: 6])
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      Instance.zone_entered(zone, player, 4629)
      move(zone, player, @report_position)
      Process.sleep(1_500)
      assert %{status: :inactive} = objective(zone, @event, 4420)
      assert %{status: :inactive} = objective(zone, @event, 4432)
    end
  end
end
