defmodule BezgelorData.CreatureVisualEffects do
  @moduledoc """
  The lasting visual effects a creature is shown with right after it is
  created (ServerSpellVisualListAdd): VisualEffect ids per Creature2 id, from
  `priv/data/creature_visual_effects.json`. A creature without an entry shows
  none. Read once.

  `priv/data/creature_pre_fight_look.json` names creatures whose effects are their look before a fight, not in it (each
  with a provenance and a basis): they lose them when they enter combat and get them back when they leave it
  (`BezgelorWorld.Zone.CreatureCombat`).
  """

  @file_name "creature_visual_effects.json"

  # The Dominion Reserves clones use Creature2ActionSet 503, whose actions
  # attach these two persistent hologram visuals. These are not capture rows.
  @projection_effects %{
    29_398 => [12_398, 12_401],
    29_400 => [12_398, 12_401],
    29_401 => [12_398, 12_401]
  }

  @doc "The VisualEffect ids of a Creature2 id (`[]` when it has none)."
  @spec get(non_neg_integer() | nil) :: [pos_integer()]
  def get(creature_id) when is_integer(creature_id), do: Map.get(all(), creature_id, [])
  def get(_creature_id), do: []

  @doc "Are the creature's effects its look before a fight only (`creature_pre_fight_look.json`)?"
  @spec until_combat?(non_neg_integer() | nil) :: boolean()
  def until_combat?(creature_id) when is_integer(creature_id), do: MapSet.member?(until_combat(), creature_id)
  def until_combat?(_creature_id), do: false

  defp until_combat do
    case :persistent_term.get({__MODULE__, :until_combat}, nil) do
      nil ->
        set =
          case decode("creature_pre_fight_look.json") do
            %{"creatures" => rows} when is_list(rows) -> MapSet.new(for %{"creature_id" => id} <- rows, is_integer(id), do: id)
            _ -> MapSet.new()
          end

        :persistent_term.put({__MODULE__, :until_combat}, set)
        set

      set ->
        set
    end
  end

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
    captured =
      case decode(@file_name) do
        %{"creature_visual_effects" => rows} ->
          for {id, effects} <- rows, {creature, ""} <- [Integer.parse(id)], is_list(effects), into: %{}, do: {creature, effects}

        _ ->
          %{}
      end

    Map.merge(@projection_effects, captured)
  end

  defp decode(file_name) do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> file_name)

    with {:ok, body} <- File.read(path),
         {:ok, doc} <- Jason.decode(body) do
      doc
    else
      _ -> %{}
    end
  end
end
