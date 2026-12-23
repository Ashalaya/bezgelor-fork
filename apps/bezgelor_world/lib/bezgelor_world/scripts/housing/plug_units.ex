defmodule BezgelorWorld.Scripts.Housing.PlugUnits do
  @moduledoc """
  What the residence's scripts share when a plug's unit (`BezgelorWorld.Housing.Plugs.prop_units/2`) brings others
  onto its plot: which unit of a plot is meant, where a place of its cell is in the zone, and taking them away again
  with the plug.
  """

  alias BezgelorWorld.Housing.Plugs
  alias BezgelorWorld.Script.Context

  # The facing whose cell every plug has.
  @facing 2
  @watch_ms 2_000

  @doc "The unit of Creature2 `creature_id` nearest to `at` within `reach` metres, or nil."
  @spec nearest(Context.t(), pos_integer(), tuple(), number()) :: map() | nil
  def nearest(ctx, creature_id, at, reach) do
    Context.creatures(ctx, creature_id)
    |> Enum.filter(&(Context.distance(&1.position, at) <= reach))
    |> Enum.min_by(&Context.distance(&1.position, at), fn -> nil end)
  end

  @doc "The place at `offset` from the centre of the plot on which plug `plug_id`'s unit of `kind` is `unit`."
  @spec place(map(), pos_integer(), atom(), {number(), number(), number()}) ::
          {float(), float(), float()}
  def place(%{position: {x, y, z}}, plug_id, kind, {dx, dy, dz}) do
    {ux, uy, uz} = Enum.find(Plugs.prop_units(plug_id, @facing), &(&1.kind == kind)).offset
    {x - ux + dx, y - uy + dy, z - uz + dz}
  end

  @doc "Take away what the script spawned with `tag`."
  @spec despawn(Context.t(), term()) :: [tuple()]
  def despawn(ctx, tag),
    do: if(Context.spawned(ctx, tag) == [], do: [], else: [{:despawn, {:spawned, tag}}])

  @doc "Take those of `spells` (a bar, a buff) that `player` has off them."
  @spec put_away(Context.t(), pos_integer(), [pos_integer()]) :: [tuple()]
  def put_away(ctx, player, spells),
    do:
      for(
        spell <- spells,
        Context.has_aura?(ctx, player, spell),
        do: {:remove_aura, player, spell}
      )

  @doc "Look every two seconds whether plug unit `unit` still stands (`watched/3` answers the timer)."
  @spec watch(pos_integer()) :: tuple()
  def watch(unit), do: {:timer, {:watch, unit}, @watch_ms}

  @doc """
  The answer to `watch/1`'s timer: while the unit stands and anything of `tags` is there, look again; once the unit
  is gone with its plug (removed, replaced or run down), what it brought goes too.
  """
  @spec watched(Context.t(), pos_integer(), [term()]) :: [tuple()]
  def watched(ctx, unit, tags) do
    cond do
      Enum.all?(tags, &(Context.spawned(ctx, &1) == [])) -> []
      Context.creature(ctx, unit) -> [watch(unit)]
      true -> Enum.flat_map(tags, &despawn(ctx, &1))
    end
  end
end
