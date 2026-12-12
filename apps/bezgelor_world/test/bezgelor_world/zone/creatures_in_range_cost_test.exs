defmodule BezgelorWorld.Zone.CreaturesInRangeCostTest do
  @moduledoc """
  `Zone.Creatures.in_range/5` over a continent-sized zone. Every spell a player casts asks it for the units near
  the spell (`Zone.Instance` `spell_world/1`, `units_near`), and it looks at every creature of the zone: on world
  51 (28,000 creatures) a player's spell execute took 23 ms at the median and up to 255 ms locally with 13
  players, two thirds of the zone's time. It must give the
  same answer as before and cost far less for the creatures that are not moving, which are nearly all of them.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.AI
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  @n 28_000

  defp now, do: System.monotonic_time(:millisecond)

  # The answer as 1.1.5 gave it: every creature at its current position, then the distance.
  defp reference(%Creatures{} = cs, position, range, include_dead, now) do
    for {_guid, c} <- cs.creatures,
        include_dead or not AI.dead?(c.ai),
        not Map.get(c, :despawned, false),
        c = put_in(c.entity.position, CreatureCombat.current_position(c, now)),
        AI.distance(c.entity.position, position) <= range,
        do: c
  end

  # A zone of `n` creatures on a 4 km square: most stand still, some walk a wander leg, some run a combat move
  # (`:move`), some are dead or despawned.
  defp zone(n, seed) do
    :rand.seed(:exsss, {seed, 7, 11})
    {{:ok, guid}, cs} = Creatures.spawn(Creatures.new(1), 1, {0.0, 0.0, 0.0})
    template = Map.fetch!(cs.creatures, guid)
    t = now()

    creatures =
      Map.new(1..n, fn i ->
        g = 1_000_000 + i
        p = {:rand.uniform() * 4000.0, :rand.uniform() * 50.0, :rand.uniform() * 4000.0}
        c = %{template | entity: %{template.entity | guid: g, position: p}, ai: AI.new(p)}

        c =
          case rem(i, 50) do
            0 ->
              {x, y, z} = p
              to = {x + 30.0, y, z + 10.0}

              %{
                c
                | ai: AI.start_wander(c.ai, [p, to], 20_000, t - :rand.uniform(25_000)),
                  entity: %{c.entity | position: to}
              }

            1 ->
              {x, y, z} = p

              Map.put(c, :move, %{
                from: p,
                to: {x - 12.0, y, z},
                started_at: t - 500,
                arrives_at: t + :rand.uniform(2000) - 1000
              })

            2 ->
              %{c | ai: %{c.ai | state: :dead}}

            3 ->
              Map.put(c, :despawned, true)

            _ ->
              c
          end

        {g, c}
      end)

    # The map is built directly here, so the index is built from it (every other writer keeps it itself).
    Creatures.reindex(%{cs | creatures: creatures})
  end

  # The index does not promise the walk's order (only the set), so the index's answers are compared sorted.
  defp keyed(creatures),
    do: creatures |> Enum.map(&{&1.entity.guid, &1.entity.position}) |> Enum.sort()

  test "the same creatures, at the same positions, as every creature looked at in turn" do
    cs = zone(6_000, 1)
    t = now()
    list = Map.values(cs.creatures)

    # Exactly at the range of a creature, and either side of it.
    queries =
      for _ <- 1..300 do
        {{:rand.uniform() * 4000.0, :rand.uniform() * 50.0, :rand.uniform() * 4000.0},
         :rand.uniform() * 60.0}
      end ++
        for c <- Enum.take_random(list, 60),
            pos = CreatureCombat.current_position(c, t),
            {x, y, z} = pos,
            {dx, dz} <- [{7.25, 0.0}, {0.0, -3.5}, {2.0, 2.0}],
            q = {x + dx, y, z + dz},
            d = AI.distance(pos, q),
            range <- [d, d * (1 - 1.0e-12), d * (1 + 1.0e-12), dx * 1.0, dz * 1.0, 0.0] do
          {q, range}
        end

    for {q, range} <- queries, dead? <- [false, true] do
      expected = reference(cs, q, range, dead?, t)
      # The walk keeps the old order; the index gives the same creatures (in no particular order).
      assert Creatures.in_range_walk(cs, q, range, dead?, t) == expected
      assert keyed(Creatures.in_range_index(cs, q, range, dead?, t)) == keyed(expected)
    end

    assert Creatures.index_consistent?(cs)
  end

  test "a zone of 28,000 creatures is looked at for a fraction of the old work" do
    cs = zone(@n, 2)
    t = now()
    q = {2000.0, 25.0, 2000.0}

    work = fn fun ->
      # Warm (code loaded, the zone's map paged in), then count the reductions of one call.
      fun.()
      {:reductions, r0} = Process.info(self(), :reductions)
      result = fun.()
      {:reductions, r1} = Process.info(self(), :reductions)
      {r1 - r0, result}
    end

    {old, expected} = work.(fn -> reference(cs, q, 30.0, false, t) end)
    {new, got} = work.(fn -> Creatures.in_range_index(cs, q, 30.0, false, t) end)

    assert keyed(got) == keyed(expected)

    # 1.1.5: about 34 reductions a creature (its current position worked out, then put on it, for every
    # creature); a creature that is not moving now costs about 12. Wall time on world 51: 10 ms to 4 ms a call.
    assert new * 2.5 <= old,
           "in_range: #{new} reductions against #{old} for the old way, over #{@n} creatures"
  end
end
