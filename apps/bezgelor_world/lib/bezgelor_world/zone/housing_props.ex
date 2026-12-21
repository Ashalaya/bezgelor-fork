defmodule BezgelorWorld.Zone.HousingProps do
  @moduledoc """
  Usable decor (active props) in a residence's zone instance.

  537 creatures are named by HousingDecorInfo.`creature2IdActiveProp` for 684
  decor (trainer dummies, critters, the mannequins' models). A placed decor
  with one has that creature standing at its position; crating, moving or
  destroying the decor removes or moves it. The client is told which unit
  belongs to which decor with ServerHousingAttachUnitToDecorItem (0x053A), to
  everyone in the residence when the prop appears and to a player entering.

  The prop is an ordinary creature (`Zone.Creatures`) marked passive: it never
  aggroes. Decor positions are residence-relative (the placement bounds are
  `(1472 + x, y, 1440 + z)` in the world, `Housing.Rules`), so a prop is spawned
  at `{1472 + x, y, 1440 + z}`. Display infos come from
  `apps/bezgelor_data/priv/data/housing_props.json` (`tools/housing/generate_props.py`).

  `reconcile/1` brings the props in line with the decor after any change; it
  walks the residence's decor once and only touches the creatures that differ
  (state: `state.housing.props`, decor id => `%{guid, creature_id, position}`).
  """

  alias BezgelorData.Housing, as: Data
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Packets.World.Housing, as: P
  alias BezgelorWorld.Housing.Props
  alias BezgelorWorld.Quest.ResidenceSteps
  alias BezgelorWorld.Zone.Creatures

  require Logger

  @origin_x 1472.0
  @origin_z 1440.0

  @doc "Spawn, move and remove the props to match the residence's decor."
  @spec reconcile(map()) :: map()
  def reconcile(%{housing: %{residence: r}} = state) do
    have = Map.get(state.housing, :props, %{})
    want = wanted(r)

    gone = Map.keys(have) -- Map.keys(want)
    state = Enum.reduce(gone, put_in(state.housing[:props], have), &remove(&2, &1))

    Enum.reduce(want, state, fn {decor_id, w}, st ->
      case Map.get(st.housing.props, decor_id) do
        nil -> spawn_prop(st, r, decor_id, w)
        %{creature_id: c, position: p} when c == w.creature_id and p == w.position -> st
        _ -> st |> remove(decor_id) |> spawn_prop(r, decor_id, w)
      end
    end)
  end

  def reconcile(state), do: state

  # decor id => %{creature_id, position, rotation} for the placed decor with an active prop.
  @doc false
  def wanted(r) do
    # Interior wallpaper (type 3) holds a HousingWallpaperInfo id, not a decor row.
    for {id, %{decor_type: type, decor_info_id: info_id} = d} <- r.decor,
        type not in [0, 3],
        %{creature2IdActiveProp: creature} when creature > 0 <- [Data.decor(info_id)],
        Props.display_info(creature) != nil,
        into: %{} do
      {x, y, z} = d.position
      {id, %{creature_id: creature, position: {x + @origin_x, y, z + @origin_z}, rotation: d.rotation}}
    end
  end

  defp spawn_prop(state, r, decor_id, %{creature_id: creature, position: {x, y, z}, rotation: rotation}) do
    spawn_def = %{
      entity_type: 0,
      creature_id: creature,
      position: [x, y, z],
      rotation: {yaw(rotation), 0.0, 0.0},
      area_id: 0,
      display_info: Props.display_info(creature),
      outfit_info: 0,
      faction1: 0,
      faction2: 0,
      respawn_time_ms: 0,
      designed: true,
      # The home's own bit in a housing quest step's mask (BezgelorWorld.Quest.ResidenceSteps): the
      # client reads it to tell the home the player has sung in from the ones still to visit.
      quest_checklist_idx: ResidenceSteps.bit(r.id),
      housing: %{residence_id: r.id, decor: decor_id, kind: :prop}
    }

    case Creatures.spawn_dynamic(state.zone_creatures, spawn_def) do
      {{:ok, guid}, cs} ->
        # Never aggro: a passive flag the combat code honours.
        cs = Creatures.update(cs, guid, &Map.update(&1, :script_flags, %{passive: true}, fn f -> Map.put(f, :passive, true) end))
        props = Map.put(state.housing.props, decor_id, %{guid: guid, creature_id: creature, position: {x, y, z}})

        Logger.info("[Housing] decor #{decor_id} of residence #{r.id}: active prop #{creature} (unit #{guid})", residence_id: r.id)
        :telemetry.execute([:bezgelor, :housing, :active_prop], %{count: 1}, %{action: :spawn, creature_id: creature})
        Bezgelor.Events.emit(:housing_active_prop, %{residence_id: r.id, decor_info_id: creature, action: :spawn})

        attach(state, r.id, decor_id, guid)
        %{state | zone_creatures: cs, housing: %{state.housing | props: props}}

      {{:error, reason}, cs} ->
        Logger.warning("[Housing] active prop #{creature} for decor #{decor_id} not spawned: #{inspect(reason)}")
        %{state | zone_creatures: cs}
    end
  end

  defp remove(state, decor_id) do
    case Map.pop(state.housing.props, decor_id) do
      {nil, _} ->
        state

      {%{guid: guid}, props} ->
        :telemetry.execute([:bezgelor, :housing, :active_prop], %{count: 1}, %{action: :remove})
        %{state | zone_creatures: Creatures.remove(state.zone_creatures, guid), housing: %{state.housing | props: props}}
    end
  end

  @doc "Tell a player entering the residence which units belong to which decor."
  @spec introduce(map(), pid()) :: :ok
  def introduce(%{housing: %{residence: r} = h}, connection) do
    for {decor_id, %{guid: guid}} <- Map.get(h, :props, %{}), do: send_attach(connection, r.id, decor_id, guid)
    :ok
  end

  def introduce(_state, _connection), do: :ok

  @doc "The unit a decor's prop is, or nil."
  @spec unit_of(map(), non_neg_integer()) :: non_neg_integer() | nil
  def unit_of(state, decor_id), do: get_in(state, [:housing, :props, decor_id, :guid])

  defp attach(state, residence_id, decor_id, guid) do
    for {_g, %{connection: pid}} <- state.player_info, do: send_attach(pid, residence_id, decor_id, guid)
    :ok
  end

  @doc false
  def send_attach(pid, residence_id, decor_id, guid) do
    packet = %P.ServerHousingAttachUnitToDecorItem{residence_id: residence_id, decor_id: decor_id, unit_id: guid}
    {:ok, writer} = P.ServerHousingAttachUnitToDecorItem.write(packet, BezgelorProtocol.PacketWriter.new())
    Connection.send_packet(pid, P.ServerHousingAttachUnitToDecorItem.opcode(), BezgelorProtocol.PacketWriter.to_binary(writer))
  end

  # The yaw of a decor's rotation quaternion (x, y, z, w).
  defp yaw({x, y, z, w}), do: :math.atan2(2 * (x * z + y * w), 1 - 2 * (x * x + y * y))
  defp yaw(_), do: 0.0
end
