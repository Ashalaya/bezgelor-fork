defmodule BezgelorWorld.Script.TimedHazardTest do
  @moduledoc """
  The timed spline hazard runner (`Script.TimedHazard`): a route's check, its staggered runners,
  their hits and their departure, on a hand-built context.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Script.{Context, TimedHazard}

  # The Everstar Grove's Tender Choshi pass (Spline2 13732-13734, world 990).
  @lanes [13_732, 13_733, 13_734]

  defp hazard(fields \\ []) do
    struct!(
      %TimedHazard{
        name: "Test",
        tag: :test,
        creature_id: 36_165,
        routes: [{:pass, @lanes, 4}],
        speed: 10.0
      },
      fields
    )
  end

  defp ctx(state, players \\ []) do
    entities = Map.new(players, fn {guid, at} -> {guid, player_entity(guid, at)} end)
    info = Map.new(players, fn {guid, _} -> {guid, %{character: %{name: "P#{guid}"}}} end)

    %Context{
      state: state,
      now: 0,
      spawned: %{},
      z: %{player_info: info, entities: entities}
    }
  end

  defp player_entity(guid, at),
    do: %BezgelorCore.Entity{
      guid: guid,
      type: :player,
      position: at,
      health: 100,
      max_health: 100
    }

  test "each route's first check comes within its first delay" do
    h = hazard(routes: [{:a, @lanes, 3}, {:b, @lanes, 2}], first_delay: {1_000, 2_000})
    {timers, state} = TimedHazard.on_load(h, nil)

    assert state == %{runners: %{}, hit: %{}}
    assert [{:timer, {:check, :a}, a}, {:timer, {:check, :b}, b}] = timers
    assert a in 1_000..2_000 and b in 1_000..2_000
  end

  test "a watched route sends its runners one after the other and plans the next check" do
    h = hazard(stagger_ms: 500, interval: {60_000, 60_000})
    at = Enum.at(TimedHazard.lane(13_732), 3)

    assert [{:timer, {:check, :pass}, 60_000} | set_offs] =
             TimedHazard.on_timer(
               h,
               {:check, :pass},
               nil,
               ctx(%{runners: %{}, hit: %{}}, [{1, at}])
             )

    assert set_offs == [
             {:timer, {:set_off, :pass, 0}, 1},
             {:timer, {:set_off, :pass, 1}, 500},
             {:timer, {:set_off, :pass, 2}, 1_000},
             {:timer, {:set_off, :pass, 3}, 1_500}
           ]
  end

  test "an unwatched route, or one whose runners are still out, waits" do
    h = hazard(retry_ms: 7_000)
    far = ctx(%{runners: %{}, hit: %{}}, [{1, {0.0, 0.0, 0.0}}])
    assert [{:timer, {:check, :pass}, 7_000}] = TimedHazard.on_timer(h, {:check, :pass}, nil, far)

    at = hd(TimedHazard.lane(13_732))
    busy = ctx(%{runners: %{{:test, :pass, 0} => %{route: :pass}}, hit: %{}}, [{1, at}])

    assert [{:timer, {:check, :pass}, 7_000}] =
             TimedHazard.on_timer(h, {:check, :pass}, nil, busy)
  end

  test "a runner spawns at the start of its lane, runs it once and leaves after it" do
    h = hazard(aura: nil, flags: %{passive: true})
    points = TimedHazard.lane(13_733)

    {actions, state} =
      TimedHazard.on_timer(h, {:set_off, :pass, 1}, nil, ctx(%{runners: %{}, hit: %{}}))

    tag = {:test, :pass, 1}
    run_ms = round(TimedHazard.length_of(points) / 10.0 * 1000) + 2_000

    assert actions == [
             {:spawn, 36_165, hd(points), %{tag: tag}},
             {:set_flags, {:spawned, tag}, %{passive: true}},
             {:patrol, {:spawned, tag}, tl(points), %{speed: 10.0, mode: :one_shot}},
             {:timer, {:gone, tag}, run_ms}
           ]

    assert state.runners == %{tag => %{route: :pass}}

    assert {[{:despawn, {:spawned, ^tag}}], %{runners: %{}}} =
             TimedHazard.on_timer(h, {:gone, tag}, nil, ctx(state))
  end

  test "runners spread over the lanes in turn, and an aura is cast when there is one" do
    h = hazard(aura: 33_658)

    {actions, _} =
      TimedHazard.on_timer(h, {:set_off, :pass, 4}, nil, ctx(%{runners: %{}, hit: %{}}))

    assert {:spawn, _, start, _} = hd(actions)
    assert start == hd(TimedHazard.lane(13_733))
    assert {:apply_aura, {:spawned, {:test, :pass, 4}}, 33_658} in actions
  end

  test "the hit test is a short cylinder" do
    h = hazard(hit_distance: 7.0, hit_height: 5.0)
    assert TimedHazard.hit?(h, {0.0, 0.0, 0.0}, {4.0, 4.5, 5.0})
    refute TimedHazard.hit?(h, {0.0, 0.0, 0.0}, {4.0, 5.5, 5.0})
    refute TimedHazard.hit?(h, {0.0, 0.0, 0.0}, {5.0, 0.0, 5.0})
  end

  test "a hazard with nothing to do to players never looks for them" do
    assert :ok =
             TimedHazard.update(hazard(), 250, ctx(%{runners: %{x: %{route: :pass}}, hit: %{}}))
  end

  test "a player who leaves is forgotten" do
    state = %{runners: %{}, hit: %{7 => 1_000, 8 => 2_000}}

    assert {[], %{hit: %{8 => 2_000}}} =
             TimedHazard.on_remove_from_map(hazard(), %{guid: 7}, ctx(state))
  end
end
