defmodule BezgelorWorld.Quest.OpeningDoorsHazardsTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.{CreatureManager, CreatureViewers}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Test.SpellPacketDecode

  defmodule HazardDriver do
    use BezgelorWorld.Script

    alias BezgelorWorld.Scripts.OpeningDoors.{FireWarnings, Hazards}

    @impl true
    def on_timer({:lab_hazard, stage, guid}, kind, ctx),
      do: Hazards.tick(stage, guid, kind, ctx)

    @impl true
    def on_signal(:warnings, players, ctx), do: FireWarnings.sync(ctx, players, state(ctx) || %{})
    def on_signal(:start, guid, _ctx), do: Hazards.start(:escape, guid)
    def on_signal(:rescue, guid, _ctx), do: Hazards.stop_attacks(guid)
    def on_signal(:stop, guid, _ctx), do: Hazards.stop(guid)
  end

  @at {1.0, -149.0, -100.0}
  # The client parser processes the preceding private spawns before the spell.
  @spell_margin if BezgelorProtocol.ClientOracle.available?(), do: 5_000, else: 1_000

  setup do
    zone = start_zone(scripts: [{:map, :all, HazardDriver, nil}])
    hold_timers(zone, script(zone, "HazardDriver").id, 0)

    opts = [position: @at, health: 10_000, luck: false, character: %{level: 24}]
    player = enter(zone, connection(), opts)
    other = enter(zone, connection(), [id: 7702] ++ opts)
    {:ok, zone: zone, player: player, other: other}
  end

  test "the whirlwind moves to the marked spot and ice hits only its owner", %{
    zone: zone,
    player: player,
    other: other
  } do
    hp = health(zone, player)
    other_hp = health(zone, other)
    tick(zone, player, :wind)
    assert [wind] = creatures_of(zone, 48_677, @at)
    unit = wind.entity.guid

    assert [%{telegraph_id: 14_245, attached_unit_id: ^unit}] =
             SpellPacketDecode.start(await_spell_start(46_973)).telegraphs

    assert wind.move.to == @at
    assert wind.move.from != @at
    refute CreatureView.shown_to?(wind, other)
    assert_action(zone, {:timer, {:lab_hazard, :escape, ^player}, 2_500, {:impact, @at}})

    tick(zone, player, {:impact, @at})
    assert SpellPacketDecode.start(await_spell_start(47_051)).primary_target_id == player
    assert_action(zone, {:visual, ^player, 46_982})
    assert eventually(fn -> health(zone, player) < hp end, 1_000)
    assert health(zone, other) == other_hp
    assert creatures_of(zone, 48_677, @at) == []
  end

  test "leaving the whirlwind dodges the impact", %{zone: zone, player: player} do
    tick(zone, player, :wind)
    Instance.player_moved(zone, player, {8.0, -149.0, -100.0}, nil)
    tick(zone, player, {:impact, @at})

    assert [%{telegraph_id: 5018, position: @at}] =
             SpellPacketDecode.start(await_spell_start(47_052, @spell_margin)).telegraphs

    refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^player, 47_051, _, _}}, &1))
    refute Enum.any?(actions(zone), &match?({_, {:visual, ^player, 46_982}}, &1))
    assert script_errors(zone) == []
  end

  test "fire burns the escaping player alone and the alert sky lasts until exit", %{
    zone: zone,
    player: player,
    other: other
  } do
    trigger(zone, "HazardDriver", :on_signal, [:start, player])
    assert eventually(fn -> aura?(zone, player, 72_924) end, 2_000)
    refute aura?(zone, other, 72_924)
    hp = health(zone, player)
    other_hp = health(zone, other)

    for guid <- [player, other],
        do: Instance.player_moved(zone, guid, {-1.5, -147.69, -95.5}, nil)

    field(zone, player, {nil, nil})

    assert SpellPacketDecode.start(await_spell_start(47_118, @spell_margin)).primary_target_id ==
             player

    assert eventually(fn -> health(zone, player) < hp end, 2_000)
    assert health(zone, other) == other_hp
    trigger(zone, "HazardDriver", :on_signal, [:rescue, player])
    refute aura?(zone, player, 47_118)
    assert aura?(zone, player, 72_924)
    trigger(zone, "HazardDriver", :on_signal, [:stop, player])
    refute aura?(zone, player, 72_924)
    assert script_errors(zone) == []
  end

  test "private wind and ice cross the rooms even when the player stands still", %{
    zone: zone,
    player: player,
    other: other
  } do
    field(zone, player, :start)

    for id <- [48_677, 48_869] do
      actors = creatures_of(zone, id, @at)
      assert length(actors) == 3

      for actor <- actors do
        refute CreatureView.shown_to?(actor, other)
        assert Context.distance(actor.spawn_position, @at) > 10
        assert actor.ai.patrol_mode == :back_and_forth
      end
    end

    [ice | _] = creatures_of(zone, 48_869, @at)

    assert eventually(
             fn ->
               unit = Instance.get_creature(zone, ice.entity.guid)
               Context.distance(unit.entity.position, ice.spawn_position) > 0.5
             end,
             3_000
           )

    field(zone, player, {nil, nil})
    refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^player, 47_051, _, _}}, &1))
    at = Instance.get_creature(zone, ice.entity.guid).entity.position
    Instance.player_moved(zone, player, at, nil)
    field(zone, player, {nil, nil})
    assert SpellPacketDecode.start(await_spell_start(47_051)).primary_target_id == player
    trigger(zone, "HazardDriver", :on_signal, [:rescue, player])
    assert creatures_of(zone, 48_677, @at) == []
    assert creatures_of(zone, 48_869, @at) == []
    assert_action(zone, {:cancel_timer, {:lab_hazard, :field, ^player}})
    assert script_errors(zone) == []
  end

  defp aura?({world, instance}, guid, spell) do
    state = :sys.get_state(Instance.via_tuple(world, instance))
    Context.has_aura?(%Context{z: state}, guid, spell)
  end

  defp field(zone, player, data),
    do: trigger(zone, "HazardDriver", :on_timer, [{:lab_hazard, :field, player}, data])

  test "movement replies omit the other player's private fires on every sync", %{
    zone: zone,
    player: player,
    other: other
  } do
    for guid <- [player, other], do: trigger(zone, "HazardDriver", :on_signal, [:start, guid])
    position = {-0.1, -152.1, -215.0}
    fires = creatures_of(zone, 48_922, position, CreatureView.view_range())
    assert length(fires) == 62

    view = CreatureView.view_range()
    forget = CreatureView.forget_range()
    empty = MapSet.new()
    assert {[], []} = Instance.view_diff(zone, position, view, forget, empty, empty)
    assert {[], []} = CreatureManager.view_diff(zone, position, view, forget, empty, empty)

    for viewer <- [player, other] do
      own = for fire <- fires, CreatureView.shown_to?(fire, viewer), do: fire.entity.guid
      assert length(own) == 31

      sync = fn known ->
        CreatureManager.view_diff(zone, position, view, forget, known, empty, viewer)
      end

      {entering, []} = sync.(MapSet.new())
      assert MapSet.new(entering, &elem(&1, 0)) == MapSet.new(own)
      assert {[], []} = sync.(MapSet.new(own))
    end
  end

  test "each visible fire has one private warning until it leaves view or the escape ends", %{
    zone: zone,
    player: player,
    other: other
  } do
    trigger(zone, "HazardDriver", :on_signal, [:start, player])
    sync = fn players -> trigger(zone, "HazardDriver", :on_signal, [:warnings, players]) end
    sync.([player, other])

    start = SpellPacketDecode.start(await_spell_start(47_111, 3_000))
    %{server_unique_id: cast, caster_id: fire, telegraphs: [circle]} = start
    assert %{telegraph_id: 9331, attached_unit_id: ^fire} = circle

    assert Context.distance(circle.position, Instance.get_creature(zone, fire).entity.position) <
             0.01

    assert_receive {:sent, :server_spell_go, <<^cast::little-32, _::binary>> = data, :ok}, 2_000
    assert %{telegraphs: [^circle], targets: []} = SpellPacketDecode.go(data)

    casts = script_state(zone, "HazardDriver")
    assert casts[fire] == {player, cast}
    assert Enum.all?(casts, fn {_, {owner, _}} -> owner == player end)
    sync.([player, other])
    assert script_state(zone, "HazardDriver") == casts

    [conn] = CreatureViewers.viewers(fire)
    CreatureViewers.remove(fire, conn)
    sync.([player, other])
    refute Map.has_key?(script_state(zone, "HazardDriver"), fire)

    assert_receive {:sent, :server_spell_interrupted1, <<^cast::little-32, _::binary>>, :ok},
                   3_000

    assert_receive {:sent, :server_spell_finish, <<^cast::little-32, _::binary>>, :ok}, 3_000

    CreatureViewers.add(fire, conn)
    sync.([player])
    assert {^player, second} = script_state(zone, "HazardDriver")[fire]
    refute second == cast
    sync.([])
    assert script_state(zone, "HazardDriver") == %{}
    assert_receive {:sent, :server_spell_finish, <<^second::little-32, _::binary>>, :ok}, 3_000
    assert script_errors(zone) == []
  end

  test "private fires persist during rescue and are removed on exit", %{
    zone: zone,
    player: player,
    other: other
  } do
    trigger(zone, "HazardDriver", :on_signal, [:start, player])
    fires = creatures_of(zone, 48_922, @at)
    assert Enum.any?(fires, &(elem(&1.entity.position, 2) > -25))
    assert Enum.any?(fires, &(elem(&1.entity.position, 2) < -290))

    for fire <- fires do
      assert fire.entity.display_info == 23_000
      assert CreatureView.shown_to?(fire, player)
      refute CreatureView.shown_to?(fire, other)
    end

    tick(zone, player, :rock)

    assert [%{telegraph_id: 2460, position: @at}] =
             SpellPacketDecode.start(await_spell_start(47_003)).telegraphs

    trigger(zone, "HazardDriver", :on_signal, [:rescue, player])
    assert creatures_of(zone, 48_756, @at) == []
    assert length(creatures_of(zone, 48_922, @at)) == length(fires)
    trigger(zone, "HazardDriver", :on_signal, [:stop, player])
    assert creatures_of(zone, 48_922, @at) == []
    assert script_errors(zone) == []
  end

  defp tick(zone, player, kind),
    do: trigger(zone, "HazardDriver", :on_timer, [{:lab_hazard, :escape, player}, kind])

  defp health(zone, guid) do
    {:ok, player} = Instance.get_entity(zone, guid)
    player.health
  end
end
