defmodule BezgelorWorld.Zone.TrampolinePadsZoneTest do
  @moduledoc """
  The trampolines of two climbs launch a player on foot who steps on one: the jump pads of the Explorer
  vista A View of Thayd (path mission 3171, GitHub #1186) and the Airboom barrels of Explosive Ascent
  (challenge 699). Each pad casts the spell of its own tag on the player, whose kind 11 ForcedMove row is
  the jump (docs/design/designed-values.md, "The vista and challenge trampolines").

  The client makes the jump, so what is checked of it here is arithmetic: that each launch is high enough,
  and lasts long enough, to reach the next pad of the climb.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Path
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Zone.SpeedPads

  @moduletag timeout: 300_000

  @control 61_394
  @control_at {4334.4, -712.6, -1715.7}
  # WorldLocation2 41858, the place of the vista (PathExplorerNode 1020).
  @vista {4375.5, -519.1, -1757.4}

  @vertical 53_187
  @steep 53_189
  @angled 53_190
  @high 56_989
  @low 56_991

  @airboom 39_097
  @boom_jump 41_263

  # The client's own fall, m/s2 (0x1403a0670 works a kind 11 launch out with it), and a player's run, m/s.
  @gravity 32.0
  @run_speed 7.0

  # How long an event may take on a loaded machine; a test goes on as soon as it comes.
  @wait 20_000

  setup do
    id = 76_000 + System.unique_integer([:positive])

    reset = fn ->
      MemoryStore.reset(id)
      Path.MemoryStore.reset(id)
    end

    reset.()
    on_exit(reset)
    {:ok, id: id}
  end

  test "#1186: the maintenance platform's jump pads launch a user of the control", %{id: id} do
    {zone, guid} = arrive(id, @control_at)
    assert [control] = creatures_of(zone, @control, @control_at, 10.0)
    use_control(zone, guid, control)

    for {creature, spell} <- [{@angled, @low}, {@vertical, @high}, {@steep, @low}] do
      pads = creatures_of(zone, creature, @control_at, 250.0)
      assert pads != []
      for pad <- pads, do: assert_launch(zone, guid, pad, spell)
    end
  end

  test "#1186: the jump pads launch a player who did not use the control", %{id: id} do
    {zone, guid} = arrive(id, @control_at)
    assert [pad] = creatures_of(zone, @angled, @control_at, 20.0)
    assert_launch(zone, guid, pad, @low)
  end

  test "a player at the control is not on the jump pad beside it", %{id: id} do
    {zone, guid} = arrive(id, {4334.4, -712.6, -1718.7})
    Instance.player_moved(zone, guid, {4333.1, -712.6, -1715.8}, nil)
    refute_packet(:server_spell_go)
  end

  test "each Airboom of Explosive Ascent launches the player who touches it", %{id: id} do
    at = {1060.0, -900.0, 360.0}
    {zone, guid} = arrive(id, at)
    booms = creatures_of(zone, @airboom, at, 250.0)
    assert length(booms) == 5
    for boom <- booms, do: assert_launch(zone, guid, boom, @boom_jump)
  end

  test "each launch of the Thayd climb reaches the next pad, and the last one the vista" do
    zone = start_zone(world_id: 51, instance_id: instance())
    assert [angled] = creatures_of(zone, @angled, @control_at, 250.0)
    assert [steep] = creatures_of(zone, @steep, @control_at, 250.0)
    vertical = zone |> creatures_of(@vertical, @control_at, 250.0) |> Enum.sort_by(&height/1)
    assert [first, third, fourth, fifth] = vertical

    climb = [angled, first, steep, third, fourth, fifth]
    assert_climb(climb ++ [%{entity: %{position: @vista}}])
  end

  test "each launch of Explosive Ascent reaches the next Airboom" do
    zone = start_zone(world_id: 51, instance_id: instance())

    zone
    |> creatures_of(@airboom, {1060.0, -900.0, 360.0}, 250.0)
    |> Enum.sort_by(&height/1)
    |> assert_climb()
  end

  # -- helpers ----------------------------------------------------------------------

  defp instance, do: 860_000 + System.unique_integer([:positive])

  defp arrive(id, position) do
    zone = start_zone(world_id: 51, instance_id: instance())

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 14, active_path: 3],
        health: 1_000_000
      )

    via = Instance.via_tuple(elem(zone, 0), elem(zone, 1))
    assert eventually(fn -> creatures_of(zone, @control, @control_at, 10.0) != [] end, 10_000)
    trace_rows(GenServer.whereis(via))
    collect_packets(300)
    {zone, guid}
  end

  # The ForcedMove rows (effect type 3) the zone works out, and no other: a trace copies the units.
  defp trace_rows(pid) do
    {:module, _} = Code.ensure_loaded(SupportEffects)
    forced_move = [3 | List.duplicate(:_, 8)]
    :erlang.trace_pattern({SupportEffects, :apply, 9}, [{forced_move, [], [{:return_trace}]}], [])
    :erlang.trace(pid, true, [:call])
    on_exit(fn -> :erlang.trace_pattern({SupportEffects, :apply, 9}, false, []) end)
  end

  # ClientActivateUnitCast, and the end of the control's own cast.
  defp use_control(zone, guid, control) do
    Instance.activate_unit(zone, guid, control.entity.guid, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)

      {:sent, :server_spell_confirm_cast, _, _} ->
        :ok
    after
      @wait -> flunk("the control started no cast")
    end

    await_packet(:server_spell_go, @wait)
    collect_packets(300)
  end

  defp assert_launch(zone, guid, pad, spell) do
    creature = pad.entity.creature_id
    {x, y, z} = pad.entity.position

    # Out of the climb at the player's own height, then in at the pad's: the straight line from the last
    # pad may cross this one, and the launch would go off before the step it is watched on.
    {_, from_y, from_z} = position(zone, guid)
    Instance.player_moved(zone, guid, {x - 100.0, from_y, from_z}, nil)
    Instance.player_moved(zone, guid, {x - 100.0, y, z}, nil)
    Instance.player_moved(zone, guid, {x - 8.0, y, z}, nil)
    collect_packets(200)
    drain_rows()

    Instance.player_moved(zone, guid, {x - 1.0, y, z}, nil)

    assert launched(guid) == spell,
           "pad #{creature} at #{inspect(pad.entity.position)} did not launch"

    await_packet(:server_spell_go, @wait)
  end

  defp position(zone, guid) do
    {:ok, player} = Instance.get_entity(zone, guid)
    player.position
  end

  # The spell of the next kind 11 row listed for player `guid`, or nil.
  defp launched(guid) do
    receive do
      {:trace, _, :return_from, {SupportEffects, :apply, 9}, {targets, _, _}} ->
        row_spell(targets, guid) || launched(guid)
    after
      @wait -> nil
    end
  end

  defp row_spell(targets, guid) do
    Enum.find_value(targets, fn %{unit: unit, effects: effects} ->
      unit.guid == guid and
        Enum.find_value(effects, fn
          %{entry: %{effectType: 3, dataBits00: 11, spellId: spell}} -> spell
          _ -> nil
        end)
    end)
  end

  defp drain_rows do
    receive do
      {:trace, _, _, _} -> drain_rows()
      {:trace, _, _, _, _} -> drain_rows()
    after
      0 -> :ok
    end
  end

  defp height(creature), do: elem(creature.entity.position, 1)

  defp assert_climb(stops) do
    for [from, to] <- Enum.chunk_every(stops, 2, 1, :discard) do
      assert %{spell4_id: spell} = SpeedPads.record(from.entity.creature_id)
      {x1, y1, z1} = from.entity.position
      {x2, y2, z2} = to.entity.position
      rise = y2 - y1
      across = :math.sqrt((x2 - x1) ** 2 + (z2 - z1) ** 2)

      # The launch speed gives the row's arc under the client's plain gravity; the spell's own
      # GravityMultiplier then slows the fall, and its MoveSpeedMultiplier the player's steering.
      arc = spell |> jump_row() |> Map.fetch!(:dataBits06) |> float()
      fall = @gravity * modifier(spell, 130)
      apex = arc * @gravity / fall
      assert apex > rise, "#{spell} lifts #{apex} m, the next stop is #{rise} m up"

      aloft = :math.sqrt(2 * apex / fall) + :math.sqrt(2 * (apex - rise) / fall)
      reach = aloft * @run_speed * modifier(spell, 100)
      assert reach > across, "#{spell} carries #{reach} m, the next stop is #{across} m away"
    end
  end

  defp jump_row(spell),
    do:
      Enum.find(
        Store.get_spell4_effects(spell),
        &(&1.effectType == 3 and &1.dataBits00 == 11)
      )

  defp modifier(spell, property) do
    spell
    |> Store.get_spell4_effects()
    |> Enum.find(&(&1.effectType == 11 and &1.dataBits00 == property))
    |> Map.fetch!(:dataBits02)
    |> float()
  end

  defp float(bits) do
    <<value::float-32>> = <<bits::32>>
    value
  end
end
