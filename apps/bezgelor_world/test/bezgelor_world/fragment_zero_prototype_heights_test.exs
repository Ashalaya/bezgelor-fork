defmodule BezgelorWorld.FragmentZeroPrototypeHeightsTest do
  @moduledoc """
  They Came from Fragment Zero!: the Prototypes stand at the height they were placed (issue #952, reports of Alpha
  invisible or under the floor and Delta inside a wall).

  The Incubation Complex's rooms are props of the client's map, and the server has no height for them: the terrain
  under the wing lies lower. A spawn sent without `keep_height` is created with the client's default movement state,
  so the client sets it down on the terrain, below the prop floor. Alpha (67526) and Delta (67528) are placed at the
  floor measured in game, so they must keep that height; Beta (67527) stands on a raw anchor height with no
  measurement, and is left as it is.

  The instance's spawns are the ones the world places (`Scripts.Expedition.phase_actions/3`), so both the height and
  the placement are checked here.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Instances
  alias BezgelorWorld.Scripts.Expedition

  @world 3180
  @phase 3

  # The prototypes and the floor each was measured standing on (Alpha and Delta); Beta has no measurement.
  @alpha 67_526
  @beta 67_527
  @delta 67_528
  @alpha_position {9455.15, -788.2, -6142.98}
  @beta_position {9401.43, -787.82, -6085.2}
  @delta_position {9468.93, -772.4, -6051.68}

  defp spawn_options(creature_id) do
    for {:spawn, ^creature_id, position, opts} <- Expedition.phase_actions(@world, @phase),
        do: {position, opts}
  end

  defp assert_at({x, y, z}, {ex, ey, ez}) do
    assert_in_delta x, ex, 0.005
    assert_in_delta y, ey, 0.005
    assert_in_delta z, ez, 0.005
  end

  test "Alpha and Delta are spawned at their measured floor and keep that height" do
    assert [{alpha, alpha_opts}] = spawn_options(@alpha)
    assert_at(alpha, @alpha_position)
    assert alpha_opts[:keep_height] == true

    assert [{delta, delta_opts}] = spawn_options(@delta)
    assert_at(delta, @delta_position)
    assert delta_opts[:keep_height] == true

    # (Beta's anchor is a raw height, not a measurement: it is left to the client)
    assert [{beta, beta_opts}] = spawn_options(@beta)
    assert_at(beta, @beta_position)
    refute Map.has_key?(beta_opts, :keep_height)
  end

  test "each prototype is placed exactly once, in phase 3 of world 3180, at its position" do
    doc = Instances.for_world(@world)
    spawns = Instances.phase_spawns(doc, :normal, @phase)

    for {creature_id, position} <- [
          {@alpha, @alpha_position},
          {@beta, @beta_position},
          {@delta, @delta_position}
        ] do
      placed = for s <- spawns, s.creature_id == creature_id, do: s.position

      assert [placed_position] = placed,
             "Creature2 #{creature_id} is placed #{length(placed)} times in phase #{@phase} of world #{@world}"

      assert_at(placed_position, position)
    end
  end
end
