defmodule BezgelorData.CreatureVisualEffects do
  @moduledoc """
  Creation effects sent with ServerSpellVisualListAdd. Each creature gets its
  captured list from `priv/data/creature_visual_effects.json`, a list from its
  client action set, or an empty list. Read once.
  """

  @file_name "creature_visual_effects.json"

  # The Dominion Reserves clones use Creature2ActionSet 503, whose actions
  # attach these two persistent hologram visuals. These are not capture rows.
  @creation_effects %{
    29_398 => [12_398, 12_401],
    29_400 => [12_398, 12_401],
    29_401 => [12_398, 12_401],
    # Opening Doors, build 16042. Creature2Action state 2, event 6 attaches
    # these effects on creation. Event 1 belongs to death and is omitted.
    # The invisible bodies of Blaze, Torrent, Geode and Vortex use action
    # sets 2302, 2305, 2309 and 2310. The client times out the initial
    # smoulder (23561) and wind (23514) while the other effects continue.
    48_059 => [23_434, 23_444, 23_442, 23_446, 23_561],
    48_071 => [23_452, 23_453, 23_458, 23_460, 23_461, 23_462, 23_468],
    48_086 => [23_479, 23_482, 23_483, 23_488, 23_485, 23_493, 23_507, 23_632],
    48_118 => [23_512, 23_514, 23_515, 23_516, 23_517],
    # Whirlwind, Ice Projectile and Water Air Effects (2402, 2409, 2433).
    48_677 => [24_016],
    48_869 => [24_067],
    49_041 => [23_935, 24_213, 24_067, 24_016],
    # Beam Target (2424), distortion bubble and its sound.
    48_983 => [24_178, 43_525],
    # Earth and Fire flows (2420, 2428), and the six decorative charges
    # (2428, 2429, 2420, 2430, 2431, 2432) in the Genesis Chamber.
    49_105 => [24_154],
    49_106 => [24_192],
    56_291 => [24_192],
    56_292 => [24_193],
    56_294 => [24_154],
    56_295 => [24_194],
    56_296 => [24_195],
    56_297 => [24_196]
  }

  @doc "The VisualEffect ids of a Creature2 id (`[]` when it has none)."
  @spec get(non_neg_integer() | nil) :: [pos_integer()]
  def get(creature_id) when is_integer(creature_id), do: Map.get(all(), creature_id, [])
  def get(_creature_id), do: []

  @doc "Every entry: `%{creature_id => [visual_effect_id]}`."
  @spec all() :: %{non_neg_integer() => [pos_integer()]}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        all = load()
        :persistent_term.put({__MODULE__, :all}, all)
        all

      all ->
        all
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    captured =
      with {:ok, body} <- File.read(path),
           {:ok, %{"creature_visual_effects" => rows}} <- Jason.decode(body) do
        for {id, effects} <- rows,
            {creature, ""} <- [Integer.parse(id)],
            is_list(effects),
            into: %{},
            do: {creature, effects}
      else
        _ -> %{}
      end

    Map.merge(@creation_effects, captured)
  end
end
