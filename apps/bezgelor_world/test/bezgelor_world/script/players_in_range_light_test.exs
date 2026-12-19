defmodule BezgelorWorld.Script.PlayersInRangeLightTest do
  @moduledoc """
  `Script.Context.players_in_range/3` (the players a boss's or an event's script aims its area
  attacks and picks at, `random_player/3` too) tests each player's position before building its
  view (alive first, then range, as before). It must return what the old code did (`players/1` filtered, kept here as
  `old_players_in_range/3`): the same players in the same order, the dead and the ghosts left out.
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  import BezgelorWorld.Test.CallCount

  alias BezgelorCore.Entity
  alias BezgelorWorld.Script.Context

  # Main's code, word for word.
  defp old_players_in_range(ctx, position, range),
    do:
      for(
        p <- Context.players(ctx),
        p.alive?,
        Context.distance(p.position, position) <= range,
        do: p
      )

  defp random_ctx(n) do
    players =
      for i <- 1..n//1 do
        guid = 0x2000_0000 + i
        # Positions on a one-metre grid, so some players sit exactly at the range.
        at =
          {100.0 + Enum.random(-40..40), Enum.random(-3..3) * 1.0, 100.0 + Enum.random(-40..40)}

        entity = %Entity{
          guid: guid,
          type: :player,
          name: "P#{i}",
          level: 20,
          position: at,
          health: Enum.random([0, nil, 1, 500, 900]),
          max_health: 900
        }

        info =
          %{character: %{id: i, name: "P#{i}", faction_id: Enum.random([166, 167])}}
          |> then(&if(rem(i, 7) == 0, do: Map.put(&1, :ghost, %{at: 1}), else: &1))
          |> then(&if(rem(i, 9) == 0, do: Map.put(&1, :pvp_team, 1), else: &1))

        {guid, entity, info}
      end

    # Some players are listed without an entity (between zones): neither search takes them.
    entities = for {guid, e, _} <- players, rem(guid, 11) != 0, into: %{}, do: {guid, e}

    %Context{
      state: nil,
      now: 0,
      spawned: %{},
      z: %{player_info: Map.new(players, fn {g, _, i} -> {g, i} end), entities: entities}
    }
  end

  test "the same players in the same order, on random players, points and ranges" do
    :rand.seed(:exsss, {2, 7, 1})

    sizes =
      for _ <- 1..3_000 do
        ctx = random_ctx(Enum.random([0, 1, 5, 20, 60, 150]))
        point = {100.0 + Enum.random(-30..30), 0.0, 100.0 + Enum.random(-30..30)}
        range = Enum.random([0.0, 1.0, 5.0, 10.0, 20.0, 35.0, 100.0])
        old = old_players_in_range(ctx, point, range)
        assert Context.players_in_range(ctx, point, range) == old
        length(old)
      end

    assert Enum.any?(sizes, &(&1 == 0))
    assert Enum.any?(sizes, &(&1 > 20))
  end

  test "no position: [] when no player is alive, and an error when one is, as before" do
    ctx = random_ctx(30)
    dead = update_in(ctx.z.entities, &Map.new(&1, fn {g, e} -> {g, %{e | health: 0}} end))
    assert old_players_in_range(dead, nil, 10.0) == []
    assert Context.players_in_range(dead, nil, 10.0) == []

    alive = update_in(ctx.z.entities, &Map.new(&1, fn {g, e} -> {g, %{e | health: 500}} end))
    old_error = catch_error(old_players_in_range(alive, nil, 10.0))
    new_error = catch_error(Context.players_in_range(alive, nil, 10.0))
    assert new_error == old_error
    assert old_error == :function_clause
  end

  test "only the live players in range get a view; the old code built every player's" do
    :rand.seed(:exsss, {2, 7, 2})

    {old_total, new_total} =
      for _ <- 1..500, reduce: {0, 0} do
        {old_total, new_total} ->
          ctx = random_ctx(Enum.random([5, 40, 150]))
          point = {100.0 + Enum.random(-30..30), 0.0, 100.0 + Enum.random(-30..30)}
          range = Enum.random([5.0, 10.0, 20.0])

          taken = length(old_players_in_range(ctx, point, range))

          {_, built} =
            calls({Context, :player_view, 2}, fn ->
              Context.players_in_range(ctx, point, range)
            end)

          {_, old_built} =
            calls({Context, :player_view, 2}, fn -> old_players_in_range(ctx, point, range) end)

          assert built == taken
          assert old_built == map_size(ctx.z.entities)
          {old_total + old_built, new_total + built}
      end

    assert new_total < old_total / 2, "built #{new_total} of #{old_total}"
  end
end
