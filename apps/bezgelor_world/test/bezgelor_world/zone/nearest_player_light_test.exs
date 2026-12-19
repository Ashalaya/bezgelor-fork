defmodule BezgelorWorld.Zone.NearestPlayerLightTest do
  @moduledoc """
  The zone's `nearest_where` (the nearest unit a check takes, for the zero-target debug note in
  `Spell.Caster`) tries the players from the nearest, as it already did the creatures, so it builds
  only the players up to the one it finds. It must find the unit the old search found (main before
  the change, kept here as `old_nearest/4`): a creature winning a tie with a player, the player
  listed first a tie between players.
  """
  use BezgelorDb.DataCase

  @moduletag no_client_data: :database

  import BezgelorWorld.Test.CallCount

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Test.LightTargets
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @centre {100.0, 0.0, 100.0}

  # Main's `nearest_where`, word for word but for its two closures: the creatures as the zone's
  # state gives them, the players as `units_near` built them (whole).
  defp old_nearest(state, world, position, radius, accept?) do
    now = System.monotonic_time(:millisecond)
    distance_to = &Telegraph.distance(position, &1)

    players_near = fn position, radius ->
      world.units_near.(position, radius) |> Enum.filter(&(&1.type == :player))
    end

    creature =
      state.zone_creatures
      |> Creatures.in_range(position, radius, false, now)
      |> Enum.sort_by(&distance_to.(&1.entity.position))
      |> Enum.find_value(fn creature ->
        unit = Unit.from_creature(creature)
        if accept?.(unit), do: unit
      end)

    player = players_near.(position, radius) |> Enum.filter(accept?)

    [creature | player]
    |> Enum.reject(&is_nil/1)
    |> Enum.min_by(&distance_to.(&1.position), fn -> nil end)
  end

  defp checks do
    [
      fn _ -> true end,
      fn _ -> false end,
      &(&1.type == :player),
      &(&1.type == :creature),
      &(&1.type == :player and rem(&1.guid, 2) == 1),
      &(&1.type == :player and rem(&1.guid, 5) == 0),
      &(&1.type == :player and Map.get(&1, :faction) == 167),
      &(Map.get(&1, :alive?, true) and Map.get(&1, :health, 1) > 0),
      &(Map.get(&1, :faction) == 171 or (&1.type == :player and rem(&1.guid, 3) == 0))
    ]
  end

  defp zone(opts) do
    state = LightTargets.zone_state(opts)
    {state, Instance.spell_world(state)}
  end

  test "nearest_where finds the unit the old search found, on random points, ranges and checks" do
    {state, world} = zone(players: 30, creatures: 25, radius: 25.0, seed: 4)
    :rand.seed(:exsss, {8, 8, 8})

    results =
      for _ <- 1..400, accept? <- checks() do
        point = LightTargets.around(@centre, :rand.uniform() * 30.0, :rand.uniform() * 6.3)
        radius = Enum.random([2.0, 6.0, 12.0, 25.0, 60.0])
        old = old_nearest(state, world, point, radius, accept?)
        new = world.nearest_where.(point, radius, accept?)
        assert new == old
        new && new.type
      end

    assert :player in results
    assert :creature in results
    assert nil in results
  end

  test "players at the same distance: the one listed first, as before; a creature at that distance wins",
       %{} do
    {state, _} = zone(players: 6, creatures: 0, seed: 5)
    point = {100.0, 0.0, 100.0}
    [g1, g2, g3 | _] = state.player_info |> Map.keys() |> Enum.sort()

    put = fn state, guid, position ->
      put_in(state, [Access.key!(:entities), guid, Access.key!(:position)], position)
    end

    away = fn state, guids ->
      Enum.reduce(guids, state, &put.(&2, &1, {200.0, 0.0, 200.0}))
    end

    state =
      state
      |> away.(Map.keys(state.player_info))
      |> put.(g1, {103.0, 0.0, 100.0})
      |> put.(g2, {100.0, 5.0, 97.0})
      |> put.(g3, {98.0, 0.0, 100.0})

    world = Instance.spell_world(state)
    order = Enum.map(state.player_info, fn {guid, _} -> guid end)

    for accept? <- [&(&1.guid != g3), fn _ -> true end] do
      old = old_nearest(state, world, point, 10.0, accept?)
      new = world.nearest_where.(point, 10.0, accept?)
      assert new == old
    end

    # g1 and g2 tie at 3 m (g3 refused): whichever the zone lists first.
    first = Enum.find(order, &(&1 in [g1, g2]))
    assert world.nearest_where.(point, 10.0, &(&1.guid != g3)).guid == first

    # A creature 3 m away beats both.
    {{:ok, cguid}, cs} = Creatures.spawn(state.zone_creatures, 1, {100.0, 0.0, 103.0})
    state = %{state | zone_creatures: cs}
    world = Instance.spell_world(state)
    old = old_nearest(state, world, point, 10.0, &(&1.guid != g3))
    assert world.nearest_where.(point, 10.0, &(&1.guid != g3)) == old
    assert old.guid == cguid
  end

  test "only the players up to the one found are built; the old search built every player near" do
    {state, world} = zone(players: 40, creatures: 0, radius: 20.0, seed: 6)
    :rand.seed(:exsss, {9, 9, 9})

    {old_total, new_total} =
      for _ <- 1..150, accept? <- checks(), reduce: {0, 0} do
        {old_total, new_total} ->
          point = LightTargets.around(@centre, :rand.uniform() * 15.0, :rand.uniform() * 6.3)
          radius = Enum.random([5.0, 12.0, 30.0])

          sorted =
            world.units_near.(point, radius)
            |> Enum.sort_by(&Telegraph.distance(point, &1.position))

          tried =
            case Enum.find_index(sorted, accept?) do
              nil -> length(sorted)
              i -> i + 1
            end

          {_, built} =
            calls({Unit, :from_player, 6}, fn -> world.nearest_where.(point, radius, accept?) end)

          {_, old_built} =
            calls({Unit, :from_player, 6}, fn ->
              old_nearest(state, world, point, radius, accept?)
            end)

          assert built == tried
          assert old_built == length(sorted)
          {old_total + old_built, new_total + built}
      end

    assert new_total < old_total / 2, "built #{new_total} of #{old_total}"
  end
end
