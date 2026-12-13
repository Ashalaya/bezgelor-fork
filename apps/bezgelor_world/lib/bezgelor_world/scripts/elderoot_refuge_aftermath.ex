defmodule BezgelorWorld.Scripts.ElderootRefugeAftermath do
  @moduledoc """
  The units of Elderoot Refuge in ruins that move (world 990): once "Everything You Ever Wanted to
  Know" (8784) is achieved, the player sees the camp burn (`designed_scenery.json`, "Elderoot Refuge
  aftermath"), with settlers fleeing about it and Dominion attack ships over the grove.

    * The Fleeing Everstar Settlers (Creature2 46754 to 46757, "Elderoot is dead") run short, fast
      legs one after another near where they stand: `panic_radius/0` m at `panic_speed/0` m/s,
      0.5 to 2.5 s apart.
    * The Firestorm Attack Ships (36051) fly a closed loop through the grove's sky at
      `ship_speed/0` m/s: the route of `routes/0` that starts nearest their spot (within 30 m), the
      first point being the spot itself, the height rising and falling by 6 m from one point to the
      next; a ship with no route near it circles a 35 m loop through its spot. They do not fight.

  How retail moved them is not known: no capture holds these units. The legs, the routes (closed
  loops of 1800 to 2900 m, kept 90 m or more from the tree, whose crown reaches 150 m over the
  ground) and the speeds are those of the Wildstarproject's NexusForever server, where they were
  played in game, and are guesses (docs/design/designed-values.md, "Elderoot Refuge aftermath").
  """
  use BezgelorWorld.Script, creature: [46_754, 46_755, 46_756, 46_757, 36_051]

  alias BezgelorWorld.Script.Context

  @ship 36_051

  @panic_radius 14.0
  @panic_speed 9.0
  @leg_gap_min 500
  @leg_gap_max 2500

  @ship_speed 16.0
  @route_start_range 30.0
  @height_step 6.0
  @fallback_radius 35.0
  @fallback_nodes 8

  # x, z of the points of each route: the north west of the zone; the south and south west; the
  # east, as far as the forward camp.
  @routes [
    [
      {-470, -3345},
      {-620, -3200},
      {-700, -2900},
      {-640, -2500},
      {-450, -2330},
      {-300, -2500},
      {-380, -2850},
      {-520, -3100}
    ],
    [
      {-575, -3262},
      {-680, -3450},
      {-600, -3700},
      {-380, -3780},
      {-150, -3680},
      {-60, -3480},
      {-250, -3430},
      {-420, -3400}
    ],
    [
      {-430, -3252},
      {-400, -3050},
      {-200, -2950},
      {100, -2900},
      {400, -3000},
      {650, -3150},
      {600, -3450},
      {350, -3550},
      {50, -3500},
      {-200, -3480},
      {-400, -3420}
    ]
  ]

  @doc "How far from where they stand the fleeing settlers run (m)."
  def panic_radius, do: @panic_radius

  @doc "How fast the fleeing settlers run (m/s)."
  def panic_speed, do: @panic_speed

  @doc "How fast the attack ships fly (m/s)."
  def ship_speed, do: @ship_speed

  @doc "The attack ships' routes, as `{x, z}` points."
  def routes, do: @routes

  @impl true
  def on_add_to_map(ctx) do
    case Context.owner(ctx) do
      %{creature_id: @ship, position: at} ->
        [
          {:set_flags, :self, %{passive: true}},
          {:patrol, :self, ship_route(at), speed: @ship_speed, mode: :cyclic}
        ]

      %{position: at} ->
        {[{:set_flags, :self, %{passive: true}} | leg(at, at)], %{home: at}}

      nil ->
        :ok
    end
  end

  @impl true
  def on_timer(:leg, _data, ctx) do
    case {Context.state(ctx), Context.owner(ctx)} do
      {%{home: home}, %{position: at}} -> leg(home, at)
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @doc """
  A ship's loop from its spot `{x, y, z}`: the route that starts nearest it (within 30 m), its first
  point the spot, the height alternating between the spot's and 6 m above; else a circle through it.
  """
  def ship_route({x, y, z}) do
    near =
      @routes
      |> Enum.map(fn [{rx, rz} | _] = route ->
        {route, :math.sqrt((rx - x) ** 2 + (rz - z) ** 2)}
      end)
      |> Enum.filter(fn {_route, d} -> d <= @route_start_range end)
      |> Enum.min_by(fn {_route, d} -> d end, fn -> nil end)

    case near do
      {[_first | rest], _d} ->
        [{x, z} | rest]
        |> Enum.with_index()
        |> Enum.map(fn {{px, pz}, i} -> {px * 1.0, y + rem(i, 2) * @height_step, pz * 1.0} end)

      nil ->
        cx = x - @fallback_radius

        for i <- 0..(@fallback_nodes - 1) do
          a = 2 * :math.pi() * i / @fallback_nodes

          {cx + @fallback_radius * :math.cos(a), y + rem(i, 2) * @height_step,
           z + @fallback_radius * :math.sin(a)}
        end
    end
  end

  # One leg from where the settler is to a random point within the panic radius of home, then the
  # next once it is run.
  defp leg({x, y, z}, {fx, _fy, fz}) do
    a = :rand.uniform() * 2 * :math.pi()
    r = :math.sqrt(:rand.uniform()) * @panic_radius
    {tx, tz} = {x + r * :math.cos(a), z + r * :math.sin(a)}
    to = {tx, y, tz}
    run_ms = round(:math.sqrt((tx - fx) ** 2 + (tz - fz) ** 2) / @panic_speed * 1000)
    gap = @leg_gap_min + :rand.uniform(@leg_gap_max - @leg_gap_min)
    [{:move_to, :self, to, @panic_speed}, {:timer, :leg, run_ms + gap}]
  end
end
