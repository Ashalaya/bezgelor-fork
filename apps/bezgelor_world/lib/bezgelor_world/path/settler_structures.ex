defmodule BezgelorWorld.Path.SettlerStructures do
  @moduledoc """
  What a Settler improvement puts up beside its depot while it stands: the buff station, the bank
  box, the mortar team. The client has no table of them: the server spawns them.

  **Derived** (docs/design/designed-values.md, "Paths"): the structure of a tier is the creature
  whose activation spell is the tier's display spell (PathSettlerImprovement.spell4IdDisplay) and
  whose description starts "Settler Template - Improvement", "Settler Template Improvement" or
  "Settler Improvement" ("Settler Template - Improvement - Activate - Max Health - Tier1": 25864,
  the Basic Max Health Station of the Maximum Health Booster). When several are, the one whose
  description names the tier ("Tier2" for the second), then the builder's faction ("Exile",
  "Dominion"), then the lowest id.

  Where the client names none (a display spell with no effect, or a structure of several units),
  `priv/data/settler_structures.json` does, each entry with its basis and provenance: by display
  spell the bank box (40755) and the mailbox (40752) of every hub, by group the Exile Mortar Strike
  Team, the Militia Outpost, the Aurin War Council. A group's entry goes first, then the rule above,
  then the spell's.

  **Designed**: where it stands. At the group's display point (`worldLocation2IdDisplayPoint`)
  when that is more than 3 units from the depot; else on a ring of `radius/0` units round the
  depot, each group of the depot at its own angle (groups in id order); on the terrain where
  there is some. Each unit of a structure stands at its offset from that place, facing the depot.
  """

  alias BezgelorData.{Store, Terrain}

  @radius 7.0
  @display_point_apart 3.0
  @key {__MODULE__, :index}

  @doc "The ring round the depot the structures stand on (units)."
  def radius, do: @radius

  @doc """
  Build both tables now: the creature index (every Creature2 row) and the data file's groups.
  `BezgelorWorld.Warmup` calls it at start-up, so that the first depot a player builds on after a
  start does not read them inside its zone. An empty table (the client tables not yet loaded) is
  not kept, so the next look builds it again.
  """
  @spec warm() :: :ok
  def warm do
    index()
    overrides()
    :ok
  end

  @doc """
  The units of a group's structure for `tier` (0-3) built by a player of `faction_id`:
  `[{creature_id, dx, dz}]`, `[]` when it has none.
  """
  @spec units(map(), non_neg_integer(), non_neg_integer() | nil) :: [
          {pos_integer(), number(), number()}
        ]
  def units(group, tier, faction_id \\ nil) do
    case Map.get(overrides().groups, group.id) do
      nil -> derived(group, tier, faction_id)
      units -> units
    end
  end

  # ActionBarSet: the spell puts a bar of its own in place of the player's.
  @action_bar_set 0x17

  @doc """
  Is the tier's display spell one the player gets only by using the structure? A selector (Attribute Boost Selector,
  Resistance Boost Selector, Combat Aid Selector) and the single-use stations (Bazooka Dispenser) put a bar to choose
  from in place of the player's own, with no time limit. Cast on everyone near the depot like a buff, it took the bar
  again every 30 s from a player who had just chosen (report 3305). False when no structure stands for the tier,
  because then there is nothing to use.
  """
  @spec cast_by_use?(map(), non_neg_integer()) :: boolean()
  def cast_by_use?(group, tier) do
    with key when is_atom(key) and key != nil <- tier_key(tier),
         {:ok, %{spell4IdDisplay: spell}} <- Store.get(:path_settler_improvements, Map.get(group, key, 0)),
         true <- Enum.any?(Store.get_spell4_effects(spell), &(Map.get(&1, :effectType) == @action_bar_set)) do
      derived(group, tier, nil) != []
    else
      _ -> false
    end
  end

  @doc """
  Where each unit of the structure stands: `[{creature_id, {x, y, z}, yaw}]`, from the depot's
  position, in `world_id`.
  """
  @spec placed(map(), [map()], {number(), number(), number()}, non_neg_integer(), [tuple()]) :: [
          {pos_integer(), {float(), float(), float()}, float()}
        ]
  def placed(group, depot_groups, {dx, _dy, dz} = depot, world_id, units) do
    {px, py, pz} = place(group, depot_groups, depot)

    for {creature, ox, oz} <- units do
      x = px + ox
      z = pz + oz
      y = Terrain.height_at(world_id, x, z) || py
      {creature, {x * 1.0, y * 1.0, z * 1.0}, :math.atan2(dx - x, dz - z)}
    end
  end

  @doc "The place of a group's structure (before each unit's offset)."
  @spec place(map(), [map()], {number(), number(), number()}) :: {float(), float(), float()}
  def place(group, depot_groups, depot) do
    {x, y, z} =
      case display_point(group) do
        {_, _, _} = p ->
          if distance(p, depot) > @display_point_apart,
            do: p,
            else: ring(group, depot_groups, depot)

        _ ->
          ring(group, depot_groups, depot)
      end

    {x * 1.0, y * 1.0, z * 1.0}
  end

  defp ring(group, depot_groups, {dx, dy, dz}) do
    ids = depot_groups |> Enum.map(& &1.id) |> Enum.sort()
    index = Enum.find_index(ids, &(&1 == group.id)) || 0
    angle = 2 * :math.pi() / max(length(ids), 1) * index
    {dx + :math.cos(angle) * @radius, dy, dz + :math.sin(angle) * @radius}
  end

  defp display_point(group) do
    with id when is_integer(id) and id > 0 <- Map.get(group, :worldLocation2IdDisplayPoint),
         {:ok, wl} <- Store.get_world_location(id) do
      {wl.position0, wl.position1, wl.position2}
    else
      _ -> nil
    end
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by) + (az - bz) * (az - bz))

  # -- the derived rule ------------------------------------------------------------------------

  defp derived(group, tier, faction_id) do
    with key when is_atom(key) <- tier_key(tier),
         improvement_id when is_integer(improvement_id) and improvement_id > 0 <-
           Map.get(group, key),
         {:ok, improvement} <- Store.get(:path_settler_improvements, improvement_id),
         spell when is_integer(spell) and spell > 0 <- Map.get(improvement, :spell4IdDisplay) do
      case Map.get(index(), spell, []) do
        [] -> Map.get(overrides().spells, spell, [])
        candidates -> [{pick(candidates, tier, faction_id), 0, 0}]
      end
    else
      _ -> []
    end
  end

  defp tier_key(0), do: :pathSettlerImprovementIdTier00
  defp tier_key(1), do: :pathSettlerImprovementIdTier01
  defp tier_key(2), do: :pathSettlerImprovementIdTier02
  defp tier_key(3), do: :pathSettlerImprovementIdTier03
  defp tier_key(_), do: nil

  defp pick(candidates, tier, faction_id) do
    tier_tag = "Tier#{tier + 1}"
    side = faction_word(faction_id)

    candidates
    |> Enum.sort_by(fn {id, description} ->
      {if(String.contains?(description, tier_tag), do: 0, else: 1),
       if(side && String.contains?(description, side), do: 0, else: 1), id}
    end)
    |> hd()
    |> elem(0)
  end

  defp faction_word(167), do: "Exile"
  defp faction_word(166), do: "Dominion"
  defp faction_word(_), do: nil

  # display spell -> [{creature_id, description}] of the Settler improvement creatures it activates
  defp index do
    case :persistent_term.get(@key, nil) do
      nil ->
        index =
          for c <- Store.list(:creatures_full),
              description = Map.get(c, :description) || "",
              settler_improvement?(description),
              spell <- [Map.get(c, :spell4IdActivate00), Map.get(c, :spell4IdActivate01)],
              is_integer(spell) and spell > 0,
              reduce: %{} do
            acc -> Map.update(acc, spell, [{c[:ID], description}], &[{c[:ID], description} | &1])
          end

        if index != %{}, do: :persistent_term.put(@key, index)
        index

      index ->
        index
    end
  end

  defp settler_improvement?(description),
    do:
      String.starts_with?(description, [
        "Settler Template - Improvement",
        # Two of the Grimvault: 47490 (Bazooka Dispenser) and 47566 (Corruptive Aura).
        "Settler Template Improvement",
        "Settler Improvement"
      ])

  defp overrides do
    key = {__MODULE__, :overrides}

    case :persistent_term.get(key, nil) do
      nil ->
        overrides =
          with {:ok, body} <-
                 File.read(
                   Path.join(
                     Application.app_dir(:bezgelor_data, "priv/data"),
                     "settler_structures.json"
                   )
                 ),
               {:ok, %{"groups" => groups, "display_spells" => spells}} <- Jason.decode(body) do
            %{groups: units_by(groups, "group_id"), spells: units_by(spells, "spell4_id")}
          else
            _ -> %{groups: %{}, spells: %{}}
          end

        if overrides != %{}, do: :persistent_term.put(key, overrides)
        overrides

      overrides ->
        overrides
    end
  end

  defp units_by(entries, key) do
    Map.new(entries, fn e -> {e[key], Enum.map(e["units"], fn [c, x, z] -> {c, x, z} end)} end)
  end
end
