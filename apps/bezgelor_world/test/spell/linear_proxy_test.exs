defmodule BezgelorWorld.Spell.LinearProxyTest do
  @moduledoc """
  ProxyLinearAE (Spell4Effects type 19, `Spell.LinearProxy`): the spell dataBits00 cast at points
  along a line from the caster, one after another. The parent spells' own telegraphs cover the
  same ground as the points.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, LinearProxy}

  # Earthen Wave: a 48 m strip from 4 m behind the caster (77707); its row casts 77708, an 8 m
  # tile centred on its point, 6 times, 8 m and 250 ms apart.
  @earthen_wave 77_707
  @earthen_wave_tile 77_708

  @creature %{
    guid: 0x4000_0001,
    type: :creature,
    position: {100.0, 0.0, 100.0},
    rotation: {0.0, 0.0, 0.0},
    alive?: true
  }

  defp row(spell4_id) do
    Enum.find(Store.get_spell4_effects(spell4_id), &(&1.effectType == 0x13))
  end

  defp ahead({x, y, z}, {px, py, pz}), do: {Float.round(px - x, 3), Float.round(py - y, 3), Float.round(pz - z, 3)}

  # The client's forward at yaw 0 (`BezgelorCore.Telegraph.point_for_telegraph/3`, angle yaw + pi/2).
  defp forward(d), do: {0.0, 0.0, Float.round(-d / 1, 3)}

  test "the points run along the caster's facing from dataBits02, dataBits06 apart, dataBits04 ms apart" do
    points = LinearProxy.points(row(@earthen_wave), @creature.position, 0.0)

    assert Enum.map(points, &ahead(@creature.position, &1.position)) == Enum.map([0, 8, 16, 24, 32, 40], &forward/1)
    assert Enum.map(points, & &1.at_ms) == [0, 250, 500, 750, 1_000, 1_250]
  end

  test "Strafing Run 33980 runs behind the caster (180), where its 57.5 m rectangle is drawn" do
    points = LinearProxy.points(row(33_980), {0.0, 0.0, 0.0}, 0.0)
    distances = Enum.map(points, fn %{position: {_, _, z}} -> Float.round(z, 3) end)

    # Behind is +z at yaw 0: 6 to 60 m, inside the rectangle from 5 to 62.5 m behind.
    assert distances == Enum.map(0..9, &(6.0 + 6 * &1))
    assert Enum.all?(distances, &(&1 >= 5.0 and &1 <= 62.5))
    assert length(Enum.uniq(Enum.map(points, & &1.at_ms))) == 10
  end

  test "Strafing Run 56376 runs ahead from 12 m, inside its rectangle from 12 m to 69.5 m" do
    points = LinearProxy.points(row(56_376), {0.0, 0.0, 0.0}, 0.0)
    assert Enum.map(points, fn %{position: {_, _, z}} -> Float.round(-z, 3) end) == Enum.map(0..9, &(12.0 + 6 * &1))
  end

  test "a creature's Earthen Wave casts its tile at each point, each later one after its interval" do
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: @earthen_wave}, @creature, 0)
    executions = run(caster, actions, [])

    delayed = for {:delayed_cast, ms, request} <- executions, do: {ms, request}
    assert Enum.map(delayed, &elem(&1, 0)) == [250, 500, 750, 1_000, 1_250]
    assert Enum.all?(delayed, fn {_, r} -> r.spell4_id == @earthen_wave_tile end)

    assert Enum.map(delayed, fn {_, r} -> ahead(@creature.position, r.ground_position) end) ==
             Enum.map([8, 16, 24, 32, 40], &forward/1)

    # The tile cast at the last point is drawn there, facing along the line.
    {_ms, last} = List.last(delayed)
    {caster, _actions} = Caster.cast(Caster.new(), last, @creature, 2_000)
    [%{telegraphs: [tile]}] = Map.values(caster.pending)
    # (its rectangle starts 4 m before the point: zPositionOffset -4, 8 m long)
    assert ahead(@creature.position, tile.position) == forward(36.0)
  end

  test "a creature with proxy helpers (an ore wurm) hands every point to the zone, the first too" do
    wurm = Map.put(@creature, :proxy_helpers, true)
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: @earthen_wave}, wurm, 0)
    executions = run(caster, actions, [], wurm)

    delayed = for {:delayed_cast, ms, request} <- executions, do: {ms, request}
    assert Enum.map(delayed, &elem(&1, 0)) == [0, 250, 500, 750, 1_000, 1_250]
    # Each carries its point, and none is the parent cast's child (the helper's cast never reports back).
    assert Enum.all?(delayed, fn {_, r} -> Map.has_key?(r, :proxy_point) and not Map.has_key?(r, :parent_cast_id) end)
  end

  # Execute the cast to its end; every action of every execution.
  defp run(caster, actions, acc, unit \\ @creature) do
    case Enum.find_value(actions, fn
           {:schedule, delay, cast_id} -> {cast_id, delay}
           _ -> nil
         end) do
      {cast_id, _delay} ->
        {caster, next} = Caster.execute(caster, cast_id, unit, 0)
        run(caster, next, acc ++ actions, unit)

      nil ->
        acc ++ actions
    end
  end
end
