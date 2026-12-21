defmodule BezgelorWorld.Scripts.Winterfest.BargainBasement do
  @moduledoc """
  The Bargain Basement station of the SuperMall (world 3094, public event 679): the group gathers
  in front of the store (4609), then "Gather the Protostar Limited-Edition Golden Plushies!" (4485,
  40 of them) before "Get all the Golden Plushies in the time limit!" (4608, four minutes) runs out,
  with "Find and retrieve the rare gold Protostar Bobbleheads" (4572, five, optional) beside it.

  The client's rows give the station: the Golden Plushie is Creature2 68341 ("WF14 - w3094 - Mall -
  Bargain Basement - Golden Plushie", its activation text "Collecting") and the Golden Protostar
  Bobblehead is 68415 ("WF14 - w3094 - Bargain Basement - Protostar Collect", a collectable unit,
  CreationTypeEnum 8). The mall places both in the store (WorldLocation2 51215); the definition
  credits 4485 with a plushie, 4572 with a bobblehead and opens both 4608 and 4572 beside the count.

  What the script adds (designed, `docs/design/designed-values.md`, "The Bargain Basement station"):

    * the four minutes end nothing: when they run out their own medal points are lost, the
      plushies go on hopping, and the station lasts until the forty are gathered. It is then won
      like one done in time;
    * a shopper who comes within #{8.0} m of a plushie startles it, and it hops #{2.0} m away from
      them at a walk; no hop takes it further than #{45.0} m from the store's centre (WorldLocation2
      51215's 62 m area), so the forty plushies stay in the store however long the station runs;
    * the bobbleheads stand where they are: they are hidden, not scattered;
    * nothing is despawned when the station ends. The store's units belong to the instance, and a
      run that plays the station again finds them where they stand.
  """
  use BezgelorWorld.Script, public_event: 679

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.PublicEvents

  @event 679
  @plushies 4485
  @gate 4608
  @plushie 68_341
  @bobblehead 68_415

  # The store (WorldLocation2 51215) and the plushies' behaviour (designed).
  @centre {344.122, -907.30, 272.641}
  @store_radius 45.0
  @startle 8.0
  @hop 2.0
  @hop_speed 3.0
  @tick_ms 1_000

  @doc "The station's gating objective, the forty plushies."
  def count_objective, do: @plushies

  @doc "The station's bonus goal, the four minutes to gather the plushies in."
  def gate_objective, do: @gate

  @doc "Creature2 id of a Golden Plushie."
  def plushie, do: @plushie

  @doc "Creature2 id of a Golden Protostar Bobblehead."
  def bobblehead, do: @bobblehead

  @doc "The centre of the store's floor (WorldLocation2 51215), as the plushies' hops measure it."
  def centre, do: @centre

  @doc "How far (metres) from `centre/0` a hopping plushie may end up."
  def store_radius, do: @store_radius

  @doc "How near (metres) a shopper startles a plushie."
  def startle_range, do: @startle

  @doc "How far (metres) a startled plushie hops."
  def hop_distance, do: @hop

  # -- hooks ---------------------------------------------------------------------------------

  @impl true
  def on_load(_ctx), do: {[{:timer, :tick, @tick_ms}], %{closed: false}}

  # Every second while the station runs: the plushies shy away from the shoppers. A station that is
  # over stops ticking, and its units stay where they stand.
  @impl true
  def on_timer(:tick, _data, ctx) do
    s = Context.state(ctx)

    cond do
      s.closed -> :ok
      station_over?(statuses(ctx)) -> {[{:cancel_timer, :tick}], %{s | closed: true}}
      true -> {hops(ctx) ++ [{:timer, :tick, @tick_ms}], s}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- what the station does ----------------------------------------------------------------

  @doc "Is the station over, from the objectives' statuses (`%{objective id => status}`): its count is done?"
  @spec station_over?(map()) :: boolean()
  def station_over?(statuses), do: Map.get(statuses, @plushies) in [:succeeded, :failed]

  @doc """
  Where a plushie at `position` hops to, with the shoppers at `shoppers` (`[{x, y, z}]`): two
  metres away from the nearest one when it is within #{@startle} m, and no further than
  #{@store_radius} m from `centre/0`; `nil` when nobody is near enough.
  """
  @spec hop({number(), number(), number()}, [{number(), number(), number()}]) ::
          {float(), float(), float()} | nil
  def hop(position, shoppers) do
    case nearest(shoppers, position) do
      nil ->
        nil

      {shopper, d} when d <= @startle ->
        away(position, shopper, d)

      _ ->
        nil
    end
  end

  # -- the plushies' flight ---------------------------------------------------------------

  defp hops(ctx) do
    shoppers = Enum.map(Context.players(ctx), & &1.position)

    for plushie <- Context.creatures(ctx, @plushie),
        plushie.alive?,
        at = hop(plushie.position, shoppers),
        at != nil,
        do: {:move_to, plushie.guid, at, @hop_speed}
  end

  defp nearest([], _position), do: nil

  defp nearest(shoppers, position) do
    Enum.min_by(shoppers, &distance(&1, position), fn -> nil end)
    |> case do
      nil -> nil
      shopper -> {shopper, distance(shopper, position)}
    end
  end

  # Away from the shopper by the hop's length; a hop that would leave the store comes back in by the
  # same length instead, so a plushie is never chased out of it.
  defp away(position, shopper, d) do
    {px, py, pz} = position
    {sx, _, sz} = shopper

    at =
      if d < 0.1,
        do: {px + @hop, py, pz},
        else: {px + (px - sx) / d * @hop, py, pz + (pz - sz) / d * @hop}

    if planar(at, @centre) > @store_radius, do: toward(at, @centre, @hop), else: at
  end

  defp toward({x, y, z}, {cx, _, cz}, length) do
    d = planar({x, y, z}, {cx, y, cz})

    if d < 0.1, do: {x, y, z}, else: {x + (cx - x) / d * length, y, z + (cz - z) / d * length}
  end

  defp planar({x, _, z}, {cx, _, cz}), do: :math.sqrt((x - cx) ** 2 + (z - cz) ** 2)
  defp distance({x1, _, z1}, {x2, _, z2}), do: planar({x1, 0.0, z1}, {x2, 0.0, z2})

  # -- the station's own state ------------------------------------------------------------

  # The objectives of the running event, by status (`%{}` when it does not run).
  defp statuses(ctx) do
    case PublicEvents.get(ctx.z).events[@event] do
      %{} = event -> Map.new(event.objectives, fn {id, o} -> {id, o.status} end)
      _ -> %{}
    end
  end
end
