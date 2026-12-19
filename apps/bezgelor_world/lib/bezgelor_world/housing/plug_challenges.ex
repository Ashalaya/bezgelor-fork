defmodule BezgelorWorld.Housing.PlugChallenges do
  @moduledoc """
  The challenges of housing plugs (pure; the zone side is `BezgelorWorld.Zone.HousingPlugs`, the
  minigames are scripts under `BezgelorWorld.Scripts.Housing`).

  ## Which plug a challenge belongs to

  Twenty-nine Challenge rows of WorldZone 1630 (Housing, the parent zone of every residence) belong
  to a plug, and the client tables say which (`plug/1`, `challenges/1`):

    * the plug's tooltip (HousingPlugItem `localizedTextIdTooltip`) quotes the challenge's name:
      Prospector Plot, "Place this plug to attempt the "Gold Grab" challenge.";
    * else the plug's name is the challenge's `localizedTextIdLocation` (the two Trench
      Battlefields: "Dominion Trench Battlefield", "Exile Trench Battlefield").

  Their `worldZoneIdRestriction` is the Housing zone, and the `triggerVolume2IdRestriction` that held
  them to their plot is a server table the client does not have. Read as a zone, every residence
  unlocked all of them, plug or not. Designed (docs/design/designed-values.md, "Housing plug
  challenges"): a plug's challenge is unlocked, started and kept on the plot holding the plug and
  nowhere else, the plot's WorldSocket rectangle with a margin of `margin/0` m (`area/1`,
  `inside?/2`). A Housing challenge no plug names (The Price of Clean Energy, Eviction Day,
  Exploding Jabbits) is unlocked nowhere: nothing in a residence could complete it.

  ## Where their units stand

  A plug's scenery is a cell of the shared map `Map\\HousingPlugs00`: its World row's
  `chunkBounds` are the cell (32 m chunks from -32768) and `plugAverageHeight` its ground (eighths
  of a metre above -2048), the encoding the plot's WorldSocket uses for the plot. The client draws
  the cell in the plot's rectangle. The challenge units are not in the cell: retail's server spawned
  them, and no source we have records where. Their places here (`layout/1`) are **derived** from the
  cell's props, as offsets from the cell's centre and ground: the Prospector's Detonator by its
  mining tools and the pool under the waterfall, the Moonshiner's spigot on its grape vat and the
  still's units on the still's props. `place/2` puts an offset on a plot. A layout belongs to a plug
  world (`worldIdPlug00..03`, by the plug's facing): a facing whose world has none gets no units.
  """

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store

  # WorldZone 1630 "Housing", the parent of Skymap (1136) and of every residence's zone.
  @housing_zone 1630

  @margin 2.0

  # Plug world id => units as {Creature2 id, {dx, dy, dz} from the cell's centre and ground, yaw}.
  # Derived from the props of the plug's cell in Map\HousingPlugs00 (see the moduledoc). East is +x
  # and north -z: the client's WorldZones named East, West, North and South lie that way (Thermock
  # Lake East and West, the Northern and Southern Orchards).
  @layouts %{
    # Prospector Plot (plug 283): world 1924, cell x -23328..-23296, z -29472..-29408, ground -1020.5.
    1924 => [
      # Detonator: between the mining tools (bucket, shovel, wheelbarrow, 7.4..9.9 east) and the
      # pool under the waterfall (1.5..2.9 east, 4.5..5.2 south).
      {45_594, {6.0, -1.2, 4.0}, 0.0},
      # Mine Spots: their explosion pattern (Spell4 44600) covers 30 m by 30 m around them; two
      # cover the 32 m by 64 m plot.
      {45_802, {0.0, -1.0, -16.0}, 0.0},
      {45_802, {0.0, -1.0, 16.0}, 0.0}
    ],
    # Moonshiner Cabin (plug 261, facing 2): world 1906, cell x -24352..-24320, z -29984..-29920,
    # ground -1023.875.
    1906 => [
      # Purple Effect: the vat of grapes (the tank of a water tower sunk to its rim, 5.3 east,
      # 3.6 north; its grapes are 2.4 m over the ground).
      {49_012, {5.3, 2.4, -3.6}, 0.0},
      # Spigot on the vat's south side, the Collection Bucket on the ground under it.
      {39_144, {5.3, 1.0, 2.2}, 0.0},
      {48_559, {5.3, -0.4, 3.0}, 0.0},
      # The still (its fireplace, 2.2 west and 16.4 north, its door 14.8 north, facing south) and
      # the two tanks beside it: seen from its door, as the retail recording shows them, the Oven
      # on the left (west, 4.6) and the Pressure Gauge on the right (east, 0.0). Each unit stands
      # on its prop at the deck's height (1.9): in the recording the selected Oven's ring lies at
      # its tank's foot on the deck. The Still's at its door: its use reaches 3 m (Spell4 41309).
      {39_158, {-2.0, 1.9, -14.6}, 0.0},
      {48_562, {-4.6, 1.9, -16.4}, 0.0},
      {48_563, {0.0, 1.9, -16.5}, 0.0}
    ]
  }

  @doc "WorldZone id of the Housing zone (1630)."
  def housing_zone, do: @housing_zone

  @doc "The margin around a plot's rectangle that is still its challenge's area (m)."
  def margin, do: @margin

  @doc "The plug a challenge belongs to, or nil."
  @spec plug(non_neg_integer()) :: non_neg_integer() | nil
  def plug(challenge_id), do: Map.get(index().plug, challenge_id)

  @doc "The challenges of a plug (ids, ascending)."
  @spec challenges(non_neg_integer()) :: [non_neg_integer()]
  def challenges(plug_id), do: Map.get(index().challenges, plug_id, [])

  @doc "Is this a challenge of the Housing zone (its area is a plot, never the zone)?"
  @spec housing?(map()) :: boolean()
  def housing?(%{worldZoneIdRestriction: @housing_zone}), do: true

  def housing?(%{worldZoneIdRestriction: r, worldZoneId: @housing_zone}) when r in [0, nil],
    do: true

  def housing?(_), do: false

  defp index do
    case :persistent_term.get({__MODULE__, :index}, nil) do
      nil ->
        index = build_index()
        if map_size(index.plug) > 0, do: :persistent_term.put({__MODULE__, :index}, index)
        index

      index ->
        index
    end
  end

  defp build_index do
    plugs =
      for p <- Data.plugs(),
          do: {p.id, text(p.localizedTextIdName), text(p.localizedTextIdTooltip)}

    links =
      for c <- Store.list(:challenges),
          housing?(c),
          name = text(c.localizedTextIdName),
          name != nil,
          plug = owner(plugs, name, text(c.localizedTextIdLocation)),
          plug != nil,
          do: {c.id, plug}

    %{
      plug: Map.new(links),
      challenges:
        links
        |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
        |> Map.new(fn {plug, ids} -> {plug, Enum.sort(ids)} end)
    }
  end

  defp owner(plugs, name, location) do
    quoted = "\"" <> name <> "\""

    case Enum.find(plugs, fn {_id, _name, tooltip} ->
           tooltip != nil and String.contains?(tooltip, quoted)
         end) do
      {id, _, _} ->
        id

      nil ->
        case location && Enum.find(plugs, fn {_id, plug_name, _} -> plug_name == location end) do
          {id, _, _} -> id
          _ -> nil
        end
    end
  end

  defp text(id) when is_integer(id) and id > 0 do
    case BezgelorData.get_text(id) do
      {:ok, ""} -> nil
      {:ok, text} -> text
      :error -> nil
    end
  end

  defp text(_), do: nil

  # -- the plot -------------------------------------------------------------------------

  @doc """
  The area of a plot's challenges: `%{x_min, z_min, x_max, z_max, y}` from its WorldSocket
  rectangle (`BezgelorData.Housing.plot_socket/1`, `y` its ground), or nil without one.
  """
  @spec area(non_neg_integer()) :: map() | nil
  def area(socket_id) when is_integer(socket_id) and socket_id > 0 do
    case Data.plot_socket(socket_id) do
      %{x_min: _, z_min: _, x_max: _, z_max: _, y: _} = socket ->
        Map.take(socket, [:x_min, :z_min, :x_max, :z_max, :y])

      _ ->
        nil
    end
  end

  def area(_), do: nil

  @doc "Is `position` in the area (`area/1`), its margin included? Height does not matter."
  @spec inside?(map() | nil, {number(), number(), number()} | nil) :: boolean()
  def inside?(%{x_min: x0, z_min: z0, x_max: x1, z_max: z1}, {x, _y, z}),
    do: x >= x0 - @margin and x <= x1 + @margin and z >= z0 - @margin and z <= z1 + @margin

  def inside?(_area, _position), do: false

  @doc """
  The challenge units of a plug world: `[%{creature_id, offset: {dx, dy, dz}, yaw}]` (see the
  moduledoc), `[]` for a world without a layout.
  """
  @spec layout(non_neg_integer()) :: [map()]
  def layout(world_id) do
    for {creature_id, offset, yaw} <- Map.get(@layouts, world_id, []),
        do: %{creature_id: creature_id, offset: offset, yaw: yaw}
  end

  @doc "The plug worlds that have a layout."
  def layout_worlds, do: Map.keys(@layouts)

  @doc """
  An offset of a layout on a plot's area: the plot's centre and ground plus the offset. A plot's
  rectangle is as long as the cell along the same axis (the residence's 1x2 plots are 32 m by 64 m
  along z, as the cells are), so the offset is not turned.
  """
  @spec place({number(), number(), number()}, map()) :: {float(), float(), float()}
  def place({dx, dy, dz}, %{x_min: x0, z_min: z0, x_max: x1, z_max: z1, y: y}),
    do: {(x0 + x1) / 2 + dx, y + dy, (z0 + z1) / 2 + dz}

  @doc "Is a plot's rectangle laid out as the layouts are (longer along z, or square)?"
  @spec upright?(map()) :: boolean()
  def upright?(%{x_min: x0, z_min: z0, x_max: x1, z_max: z1}), do: x1 - x0 <= z1 - z0

  @doc "The plug world drawn for a plug at a facing (HousingPlugItem `worldIdPlug00..03`), or nil."
  @spec plug_world(map() | nil, integer()) :: non_neg_integer() | nil
  def plug_world(%{} = plug, facing) when facing in 0..3 do
    case Map.get(plug, :"worldIdPlug0#{facing}") do
      id when is_integer(id) and id > 0 -> id
      _ -> nil
    end
  end

  def plug_world(_plug, _facing), do: nil
end
