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
  "Dominion" or "Dom"), then the lowest id.

  Where the client names none (a display spell with no effect, or a structure of several units),
  `priv/data/settler_structures.json` does, each entry with its basis and provenance: by display
  spell the bank box (40755) and the mailbox (40752) of every hub, by group the Exile Mortar Strike
  Team, the Militia Outpost, the Aurin War Council. A group's entry goes first, then the rule above,
  then the spell's.

  **Reference**: the vendors, banks, mailboxes, taxis and guards of the other tiers the client names
  nothing for (their display spells, "Merchant - Settler Improvemnt - JGP - Tier 1" 40746 and its kin,
  have no effects) are where Jabbithole's users saw them beside the depot:
  `priv/data/settler_structure_sightings.json`, written by
  `tools/ground_truth/jabbithole_settler_structures.py` (Quartermaster Dorne 35745 beside the Pikefall
  Expedition depot in Algoroc). Each unit stands at its sighting, on the terrain where that is within
  2 units of the sighting's height. A tier the file has no units for at this depot puts up the unit
  every sighted tier of its display spell was, where they all agree (the file's `display_spells`: the
  Settler Digital Bank Box 18838 of all 41 sighted banks, display spell 40755), on the ring below; else
  nothing.

  **Designed**: where it stands. At the group's display point (`worldLocation2IdDisplayPoint`)
  when that is more than 3 units from the depot; else on a ring of `radius/0` units round the
  depot, each group of the depot at its own angle (groups in id order); on the terrain where
  that is at most 6 units above the depot and 0.5 below it, else at the depot's height (a depot in an
  interior, such as Star-Comm Station's in Levian Bay, stands under the terrain). Each unit of a
  structure stands at its offset from that place, facing the depot.
  """

  alias BezgelorData.{Store, Terrain}

  @radius 7.0
  @display_point_apart 3.0
  @key {__MODULE__, :index}
  # A sighted structure belongs to the depot spawn it was seen beside (the file names its position).
  @same_depot 5.0
  # The terrain gives a sighting's height only this close to it (a unit on a platform keeps its own).
  @ground_snap 2.0
  # A structure on the ring round its depot takes the terrain up to this many units above the
  # depot's height (a slope 7 units away), else the depot's height (`ring_ground/4`).
  @ring_snap 6.0
  # ... and terrain only this far below it (`ring_ground/4`).
  @ring_drop 0.5

  @doc "The ring round the depot the structures stand on (units)."
  def radius, do: @radius

  @doc """
  Build the tables now: the creature index (every Creature2 row) and the two data files.
  `BezgelorWorld.Warmup` calls it at start-up, so that the first depot a player builds on after a
  start does not read them inside its zone. An empty table (the client tables not yet loaded) is
  not kept, so the next look builds it again.
  """
  @spec warm() :: :ok
  def warm do
    index()
    overrides()
    sightings()
    display_spells()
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
      nil ->
        case derived(group, tier, faction_id) do
          [] -> agreed(group, tier)
          units -> units
        end

      units ->
        units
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
      y = ring_ground(world_id, x, py, z)
      {creature, {x * 1.0, y * 1.0, z * 1.0}, :math.atan2(dx - x, dz - z)}
    end
  end

  @doc """
  Where each unit of a tier's structure stands beside the depot at `depot_pos` in `world_id`:
  `[{creature_id, {x, y, z}, yaw}]`, facing the depot. The units Jabbithole's users saw beside this
  depot when the file has them, else `units/3` placed by `placed/5`.
  """
  @spec stand(
          map(),
          non_neg_integer(),
          non_neg_integer() | nil,
          [map()],
          {number(), number(), number()},
          non_neg_integer()
        ) :: [{pos_integer(), {float(), float(), float()}, float()}]
  def stand(group, tier, faction_id, depot_groups, {dx, _dy, dz} = depot_pos, world_id) do
    case sighted(group.id, tier, world_id, depot_pos) do
      [] ->
        case chosen_place(group.id, world_id, depot_pos) do
          {px, py, pz} ->
            for {creature, ox, oz} <- units(group, tier, faction_id) do
              x = px + ox
              z = pz + oz
              {creature, {x * 1.0, py * 1.0, z * 1.0}, :math.atan2(dx - x, dz - z)}
            end

          nil ->
            placed(group, depot_groups, depot_pos, world_id, units(group, tier, faction_id))
        end

      units ->
        for {creature, {x, y, z}} <- units do
          {creature, {x * 1.0, ground(world_id, x, y, z) * 1.0, z * 1.0},
           :math.atan2(dx - x, dz - z)}
        end
    end
  end

  @doc """
  The units Jabbithole's users saw for a group's `tier` beside the depot at `depot_pos` in
  `world_id`: `[{creature_id, {x, y, z}}]`, `[]` when the file has none there.
  """
  @spec sighted(
          pos_integer(),
          non_neg_integer(),
          non_neg_integer(),
          {number(), number(), number()}
        ) ::
          [{pos_integer(), {number(), number(), number()}}]
  def sighted(group_id, tier, world_id, depot_pos) do
    sightings()
    |> Map.get({group_id, tier}, [])
    |> Enum.find_value([], fn {world, depot, units} ->
      if world == world_id and distance(depot, depot_pos) <= @same_depot, do: units
    end)
  end

  # A place a tester chose for a group's structure beside one depot (`places` in
  # `settler_structures.json`), where no one saw it and the ring put it in a prop the server does not
  # know of (Fort Vigilance's crates): `{x, y, z}` or nil.
  defp chosen_place(group_id, world_id, depot_pos) do
    overrides()
    |> Map.get(:places, [])
    |> Enum.find_value(fn {g, w, depot, pos} ->
      if g == group_id and w == world_id and distance(depot, depot_pos) <= @same_depot, do: pos
    end)
  end

  # A ring unit's height: terrain up to `@ring_snap` above the depot's height (a slope rising
  # 7 units away), but only up to `@ring_drop` below it. Terrain further below is under a floor
  # the depot stands on: at Fort Vigilance (48020, Wilderrun) the terrain 4.4 units below the
  # depot's platform put the Harvest Guide in the ground, and 2 units below it the Travel Speed
  # Booster under the platform's edge (playtest).
  defp ring_ground(world_id, x, y, z) do
    case Terrain.height_at(world_id, x, z) do
      h when is_number(h) and h - y <= @ring_snap and y - h <= @ring_drop -> h
      _ -> y
    end
  end

  # The terrain's height where it is near `y`, else `y`: a depot in an interior (Star-Comm Station in
  # Levian Bay, the Elder Vault, 300 units under the hill) stands under the terrain, whose height there
  # is the hilltop's.
  defp ground(world_id, x, y, z, snap \\ @ground_snap) do
    case Terrain.height_at(world_id, x, z) do
      h when is_number(h) and abs(h - y) <= snap -> h
      _ -> y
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
    with spell when is_integer(spell) <- display_spell(group, tier) do
      case Map.get(index(), spell, []) do
        [] -> Map.get(overrides().spells, spell, [])
        candidates -> [{pick(candidates, tier, faction_id), 0, 0}]
      end
    else
      _ -> []
    end
  end

  # The unit every sighted tier of the display spell was (the sightings file's "display_spells"), for a
  # tier no one saw beside its depot: the Settler Digital Bank Box 18838 of "Bank Box - Settler
  # Improvement - JGP - Tier 1" (40755), seen as that box at all 41 sighted depots.
  defp agreed(group, tier) do
    with spell when is_integer(spell) <- display_spell(group, tier),
         creature when is_integer(creature) <- Map.get(display_spells(), spell) do
      [{creature, 0, 0}]
    else
      _ -> []
    end
  end

  defp display_spell(group, tier) do
    with key when is_atom(key) <- tier_key(tier),
         improvement_id when is_integer(improvement_id) and improvement_id > 0 <-
           Map.get(group, key),
         {:ok, improvement} <- Store.get(:path_settler_improvements, improvement_id),
         spell when is_integer(spell) and spell > 0 <- Map.get(improvement, :spell4IdDisplay) do
      spell
    else
      _ -> nil
    end
  end

  defp tier_key(0), do: :pathSettlerImprovementIdTier00
  defp tier_key(1), do: :pathSettlerImprovementIdTier01
  defp tier_key(2), do: :pathSettlerImprovementIdTier02
  defp tier_key(3), do: :pathSettlerImprovementIdTier03
  defp tier_key(_), do: nil

  defp pick(candidates, tier, faction_id) do
    tier_tag = ~r/\bTier ?#{tier + 1}\b/i
    side = faction_word(faction_id)

    candidates
    |> Enum.sort_by(fn {id, description} ->
      {if(Regex.match?(tier_tag, description), do: 0, else: 1),
       if(side && Regex.match?(side, description), do: 0, else: 1), id}
    end)
    |> hd()
    |> elem(0)
  end

  # The designers wrote the side three ways: "Exile"/"Exile1", "Dominion", and "Dom"/"DOM"
  # (the Harvest Guides 23081/25852/25854 say "Tier1 Dom").
  defp faction_word(167), do: ~r/\bExile/i
  defp faction_word(166), do: ~r/\bDom(inion)?\b/i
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

  # {group_id, tier} -> [{world_id, depot {x, y, z}, [{creature_id, {x, y, z}}]}]
  defp sightings do
    key = {__MODULE__, :sightings}

    case :persistent_term.get(key, nil) do
      nil ->
        sightings =
          with {:ok, body} <-
                 File.read(
                   Path.join(
                     Application.app_dir(:bezgelor_data, "priv/data"),
                     "settler_structure_sightings.json"
                   )
                 ),
               {:ok, %{"groups" => groups}} <- Jason.decode(body) do
            Enum.reduce(groups, %{}, fn g, acc ->
              [dx, dy, dz] = g["depot"]

              units =
                for %{"creature_id" => c, "position" => [x, y, z]} <- g["units"],
                    do: {c, {x, y, z}}

              Map.update(
                acc,
                {g["group_id"], g["tier"]},
                [{g["world_id"], {dx, dy, dz}, units}],
                &(&1 ++ [{g["world_id"], {dx, dy, dz}, units}])
              )
            end)
          else
            _ -> %{}
          end

        :persistent_term.put(key, sightings)
        sightings

      sightings ->
        sightings
    end
  end

  # display spell -> creature_id, from the sightings file's "display_spells"
  defp display_spells do
    key = {__MODULE__, :display_spells}

    case :persistent_term.get(key, nil) do
      nil ->
        spells =
          with {:ok, body} <- File.read(sightings_path()),
               {:ok, %{"display_spells" => rows}} <- Jason.decode(body) do
            Map.new(rows, &{&1["display_spell"], &1["creature_id"]})
          else
            _ -> %{}
          end

        :persistent_term.put(key, spells)
        spells

      spells ->
        spells
    end
  end

  defp sightings_path,
    do:
      Path.join(
        Application.app_dir(:bezgelor_data, "priv/data"),
        "settler_structure_sightings.json"
      )

  defp overrides do
    key = {__MODULE__, :overrides}

    case :persistent_term.get(key, nil) do
      nil ->
        file =
          with {:ok, body} <-
                 File.read(
                   Path.join(
                     Application.app_dir(:bezgelor_data, "priv/data"),
                     "settler_structures.json"
                   )
                 ),
               {:ok, %{"groups" => groups, "display_spells" => spells} = json} <- Jason.decode(body) do
            %{
              groups: units_by(groups, "group_id"),
              spells: units_by(spells, "spell4_id"),
              places:
                for p <- Map.get(json, "places", []) do
                  [dx, dy, dz] = p["depot"]
                  [x, y, z] = p["position"]
                  {p["group_id"], p["world_id"], {dx, dy, dz}, {x, y, z}}
                end
            }
          else
            _ -> %{groups: %{}, spells: %{}}
          end

        if overrides != %{}, do: :persistent_term.put(key, overrides)
        overrides

      file ->
        file
    end
  end

  defp units_by(entries, key) do
    Map.new(entries, fn e -> {e[key], Enum.map(e["units"], fn [c, x, z] -> {c, x, z} end)} end)
  end
end
