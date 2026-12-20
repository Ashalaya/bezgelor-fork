defmodule BezgelorData.RestCycles do
  @moduledoc """
  The creatures that rest between walks, per Creature2 id, from
  `priv/data/creature_rest_cycles.json`: they lie in a rest pose (the Shoveljaws dug into the
  ground with only their backs showing, the Whimthorns hidden as plants), now and then get up,
  walk a few metres around their spawn and lie down again (`BezgelorCore.RestCycle`).

  Each entry names its poses as `[StandState, Emotes id]` pairs, sent as ServerEntityStandState:
  `pose`, the rest pose it holds (7 Emote with Emotes 80, whose loop is
  Default_Cast_Burrow_Loop); `down`, the way into it (optional: 2 with Emotes 32 `/sleep`,
  whose transition from Default_Stand is Default_StandtoSleep), played `down_ms` before the pose
  is held; `up`, the way out (optional: 7 with Emotes 151, Default_Cast_Burrow_Up), played
  `rise_ms` before it walks. Then: `rest_ms`, how long it lies, `[min, max]`; `walk_m`, how far
  from its spawn it may walk, `[min, max]` metres (0: it lies until it is disturbed);
  `settle_ms`, how long it stands after a walk, a fight or a respawn before it lies down. A
  creature without an entry does not rest. Read once.
  """

  @file_name "creature_rest_cycles.json"

  @type pose :: {non_neg_integer(), non_neg_integer()}
  @type entry :: %{
          pose: pose(),
          down: pose() | nil,
          up: pose() | nil,
          rest_ms: {pos_integer(), pos_integer()},
          down_ms: non_neg_integer(),
          rise_ms: non_neg_integer(),
          walk_m: {number(), number()},
          settle_ms: non_neg_integer()
        }

  @doc "The rest cycle of a Creature2 id, or nil."
  @spec get(non_neg_integer() | nil) :: entry() | nil
  def get(creature_id) when is_integer(creature_id), do: Map.get(all(), creature_id)
  def get(_creature_id), do: nil

  @doc "Every entry, by Creature2 id."
  @spec all() :: %{non_neg_integer() => entry()}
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

    with {:ok, body} <- File.read(path),
         {:ok, %{"creature_rest_cycles" => rows}} <- Jason.decode(body) do
      for {id, row} <- rows,
          {creature, ""} <- [Integer.parse(id)],
          entry = entry(row),
          entry != nil,
          into: %{},
          do: {creature, entry}
    else
      _ -> %{}
    end
  end

  defp entry(%{"pose" => [state, emote], "rest_ms" => [rest_min, rest_max]} = row)
       when is_integer(state) and is_integer(emote) and is_integer(rest_min) and is_integer(rest_max) and
              rest_min > 0 and rest_max >= rest_min do
    [walk_min, walk_max] = Map.get(row, "walk_m", [0, 0])

    %{
      pose: {state, emote},
      down: pose(row["down"]),
      up: pose(row["up"]),
      rest_ms: {rest_min, rest_max},
      down_ms: Map.get(row, "down_ms", 0),
      rise_ms: Map.get(row, "rise_ms", 0),
      walk_m: {walk_min, walk_max},
      settle_ms: Map.get(row, "settle_ms", 0)
    }
  end

  defp entry(_row), do: nil

  defp pose([state, emote]) when is_integer(state) and is_integer(emote), do: {state, emote}
  defp pose(_), do: nil
end
