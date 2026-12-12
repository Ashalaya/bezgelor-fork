defmodule BezgelorWorld.Zone.CreaturesGridTest do
  @moduledoc """
  `Zone.Creatures.in_range/5` with its spatial index answers exactly as a scan
  of every creature does (the same struct with the index turned off), through
  spawns, wander legs, forced moves, deaths, despawned corpses and removals.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.AI
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.Creatures

  @world 1

  setup do
    on_exit(fn -> CreatureViewers.remove_all(self()) end)
    :ok
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp rand_pos(rng) do
    {x, rng} = :rand.uniform_s(rng)
    {z, rng} = :rand.uniform_s(rng)
    {y, rng} = :rand.uniform_s(rng)
    {{x * 2000.0 - 1000.0, y * 50.0 - 900.0, z * 2000.0 - 1000.0}, rng}
  end

  defp near({x, y, z}, rng, spread) do
    {dx, rng} = :rand.uniform_s(rng)
    {dz, rng} = :rand.uniform_s(rng)
    {{x + (dx - 0.5) * spread, y, z + (dz - 0.5) * spread}, rng}
  end

  defp guids(list), do: list |> Enum.map(& &1.entity.guid) |> Enum.sort()

  defp assert_same(cs, rng, queries) do
    scan = %{cs | grid: nil}
    t = now()

    Enum.reduce(1..queries, rng, fn i, rng ->
      {pos, rng} = rand_pos(rng)
      {r, rng} = :rand.uniform_s(rng)
      range = Enum.at([2.0, 10.0, 35.0, 60.0, 150.0, 400.0, 2500.0], rem(i, 7)) * (0.5 + r)
      dead? = rem(i, 2) == 0

      # in_range/5 defaults to the walk (the switch is off in the release), so the index is asked directly.
      assert guids(Creatures.in_range_index(cs, pos, range, dead?, t)) ==
               guids(Creatures.in_range_walk(scan, pos, range, dead?, t)),
             "query #{i} at #{inspect(pos)} range #{range} include_dead #{dead?}"

      rng
    end)
  end

  test "the index finds the same creatures as a full scan" do
    rng = :rand.seed_s(:exsss, {7, 11, 13})

    # 1,500 creatures, a third of them packed into a few camps.
    {cs, rng, all} =
      Enum.reduce(1..1500, {Creatures.new(@world), rng, []}, fn i, {cs, rng, all} ->
        {pos, rng} = rand_pos(rng)
        {pos, rng} = if rem(i, 3) == 0, do: near({100.0, -880.0, -200.0}, rng, 120.0), else: {pos, rng}
        {{:ok, guid}, cs} = Creatures.spawn(cs, rem(i, 3) + 1, pos)
        {cs, rng, [guid | all]}
      end)

    rng = assert_same(cs, rng, 300)

    t = now()

    # Wander legs (stored position = the leg's end), some long, some in progress,
    # some over; forced moves (the :move leg); a few creatures stepped elsewhere.
    {cs, rng} =
      all
      |> Enum.with_index()
      |> Enum.reduce({cs, rng}, fn {guid, i}, {cs, rng} ->
        c = Creatures.get(cs, guid, t)
        start = c.entity.position
        {finish, rng} = near(start, rng, if(rem(i, 50) == 0, do: 600.0, else: 60.0))

        cs =
          case rem(i, 5) do
            0 ->
              Creatures.update(cs, guid, fn c ->
                %{c | ai: AI.start_wander(c.ai, [start, finish], 20_000, t - 10_000), entity: %{c.entity | position: finish}}
              end)

            1 ->
              Creatures.update(cs, guid, fn c ->
                Map.put(c, :move, %{from: start, to: finish, started_at: t - 500, arrives_at: t + 1500})
              end)

            2 ->
              Creatures.update(cs, guid, fn c -> put_in(c.entity.position, finish) end)

            _ ->
              cs
          end

        {cs, rng}
      end)

    rng = assert_same(cs, rng, 300)

    # Deaths, despawned corpses and removals.
    cs =
      all
      |> Enum.with_index()
      |> Enum.reduce(cs, fn {guid, i}, cs ->
        case rem(i, 7) do
          0 ->
            {{:ok, :killed, _}, cs} = Creatures.damage(cs, guid, 12_345, 10_000_000, t)
            if rem(i, 14) == 0, do: Creatures.despawn_corpse(cs, guid), else: cs

          3 ->
            Creatures.remove(cs, guid)

          _ ->
            cs
        end
      end)

    rng = assert_same(cs, rng, 300)

    # Every creature filed is still there, and no removed one is left in a cell.
    for {_cell, members} <- cs.grid, {guid, true} <- members, do: assert(Map.has_key?(cs.creatures, guid))
    for {guid, _cells} <- cs.grid_cells, do: assert(Map.has_key?(cs.creatures, guid))
    assert map_size(cs.grid_cells) == map_size(cs.creatures)

    # Respawns go back to their spawn point.
    cs =
      Enum.reduce(all, cs, fn guid, cs ->
        if Map.has_key?(cs.creatures, guid), do: Creatures.respawn(cs, guid), else: cs
      end)

    assert_same(cs, rng, 300)
  end

  test "a struct without the index still answers (a full scan)" do
    {{:ok, a}, cs} = Creatures.spawn(Creatures.new(@world), 1, {0.0, 0.0, 0.0})
    cs = %{cs | grid: nil}
    assert [%{entity: %{guid: ^a}}] = Creatures.in_range(cs, {1.0, 0.0, 0.0}, 5.0, false, now())
  end
end
