defmodule BezgelorWorld.Scripts.ExplorerHiddenPaths do
  @moduledoc """
  The Hidden Paths of the Northern Wilds: an Explorer uses an Explorer-only object and a way of
  "Hidden Path" slabs (Creature2 12973, "Hidden Path - Northern Wilds - Explorer Mission
  Object") appears up a pillar or a cliff to a vista, for them alone, and crumbles after a while.
  The server places the slabs: none is in the captures, so without them the two vistas cannot be
  reached.

    * the "Unusual Rock" (12946, "Examining Unusual Rock", activation spell 55777 "Instant
      Activate + Set Busy (35 s)", Explorer only, prerequisite 2967) halfway up the pillar between
      the Coldburrow Cavern and Camp Icefury: a way from the rock to the vista of "Direct
      Survivors to Camp" (mission 35, WorldLocation2 8912), 26 m higher;
    * the two "Hidden Path" switches (12982, "Revealing Path") of "Sniper Support" (mission 36)
      at Camp Icefury: the lower one makes a way up to the upper one, the upper one a way on to the
      vista (WorldLocation2 9286). "An interactive rock near its base that spawns a hidden path
      (keep climbing) and a second one further on" (a walkthrough of the zone's Explorer missions).

  Using the object again starts its way over; a player of another path gets nothing. Logs
  `[HiddenPath]`.

  **Guess** (docs/design/designed-values.md, "Explorer Hidden Paths"): the slabs stand on a
  straight line from the object to the next point, as many as keep each step within a jump
  (`max_rise/0` up, `max_run/0` across), never under the terrain; a slab's origin is
  `surface_offset/0` under where it is walked on (the slab is a rock about 4.3 m thick); the way
  lasts `lifetime_ms/1` (the rock is busy 35 s). Retail placed them and no capture saw them. Tuned
  in the game on a NexusForever server: fewer, higher steps were easier to climb.
  """
  use BezgelorWorld.Script, map: [426]

  require Logger

  alias BezgelorWorld.Script.Context

  @slab 12_973
  @rock 12_946
  @switch 12_982
  @explorer 3

  @rock_vista {4469.87, -701.59, -5516.24}
  @first_switch {4590.925, -713.1899, -5288.584}
  @second_switch {4643.363, -683.6536, -5299.523}
  @switch_vista {4614.0, -668.0, -5251.0}

  @max_rise 2.2
  @max_run 6.0
  @surface_offset -4.3

  @doc "The highest step of a way (units)."
  def max_rise, do: @max_rise
  @doc "The longest step across (units)."
  def max_run, do: @max_run
  @doc "How far a slab's origin is under where it is walked on (units)."
  def surface_offset, do: @surface_offset

  @doc "How long the way of an object stays (ms)."
  def lifetime_ms(@rock), do: 40_000
  def lifetime_ms(_switch), do: 45_000

  @impl true
  def on_load(_ctx), do: {[], %{ways: %{}, next: 1}}

  @impl true
  def on_activate(%{type: :player, guid: guid} = player, %{creature_id: id} = unit, _kind, ctx)
      when id in [@rock, @switch] do
    if Map.get(player, :path) == @explorer, do: reveal(guid, player, unit, ctx), else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # A player who comes later does not see the ways the others opened.
  @impl true
  def on_add_to_map(%{type: :player, guid: guid}, ctx) do
    for {{owner, _source}, %{tag: tag}} <- Context.state(ctx).ways,
        owner != guid,
        do: {:hide_from, guid, {:spawned, tag}}
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_timer({:crumble, key}, n, ctx) do
    s = Context.state(ctx)

    case s.ways[key] do
      %{n: ^n, tag: tag} -> {[{:despawn, {:spawned, tag}}], %{s | ways: Map.delete(s.ways, key)}}
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp reveal(guid, player, %{guid: source, creature_id: id, position: position}, ctx) do
    s = Context.state(ctx)
    key = {guid, source}
    {from, to} = way(id, position)
    tag = {:hidden_path, s.next}
    slabs = slabs(from, to, ctx.world_id)

    old =
      case s.ways[key] do
        %{tag: old} -> [{:despawn, {:spawned, old}}]
        nil -> []
      end

    others =
      for p <- Context.players(ctx), p.guid != guid, do: {:hide_from, p.guid, {:spawned, tag}}

    Logger.info(
      "[HiddenPath] #{Map.get(player, :name)} opens a way of #{length(slabs)} slabs from #{id}"
    )

    actions =
      old ++
        Enum.map(slabs, &{:spawn, @slab, &1, %{tag: tag}}) ++
        others ++ [{:timer, {:crumble, key}, lifetime_ms(id), s.next}]

    {actions, %{s | ways: Map.put(s.ways, key, %{tag: tag, n: s.next}), next: s.next + 1}}
  end

  # The rock's way goes to its vista; the switch nearer the lower one goes to the upper one (ending
  # a little under it, so it can be used from the way), the other to the vista.
  defp way(@rock, position), do: {position, @rock_vista}

  defp way(@switch, position) do
    if distance(position, @first_switch) <= distance(position, @second_switch) do
      {x, y, z} = @second_switch
      {@first_switch, {x, y - 1.0, z}}
    else
      {@second_switch, @switch_vista}
    end
  end

  @doc """
  The slabs of a way from `from` to `to` (the first one step after `from`, the last at `to`),
  as the positions of their origins.
  """
  def slabs({fx, fy, fz}, {tx, ty, tz}, world_id) do
    rise = abs(ty - fy)
    run = :math.sqrt((tx - fx) * (tx - fx) + (tz - fz) * (tz - fz))
    count = max(1, ceil(max(rise / @max_rise, run / @max_run)))

    for i <- 1..count do
      t = i / count
      {x, y, z} = {fx + (tx - fx) * t, fy + (ty - fy) * t, fz + (tz - fz) * t}

      # Never under the terrain where the map has some close under the line (a cliff climbs
      # faster than the way).
      y =
        case BezgelorData.Terrain.height_at(world_id, x, z) do
          h when is_number(h) and h + 0.3 > y and h - y < 12 -> h + 0.3
          _ -> y
        end

      {x, y + @surface_offset, z}
    end
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by) + (az - bz) * (az - bz))
end
