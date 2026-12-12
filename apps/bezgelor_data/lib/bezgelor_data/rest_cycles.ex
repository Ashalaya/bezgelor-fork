defmodule BezgelorData.RestCycles do
  @moduledoc """
  The creatures that rest between walks, per Creature2 id, from
  `priv/data/creature_rest_cycles.json`: they lie in the rest pose of an emote (the Shoveljaw
  Crusher's `/sleep` pose is dug into the ground, only its back showing), now and then get
  up, walk a few metres around their spawn and lie down again (`BezgelorCore.RestCycle`).

  Each entry: `emote_id`, the Emotes row whose StandState and loop the rest pose is (32,
  "sleep": StandState 2, Default_Sleep); `rest_ms`, how long it lies, `[min, max]`;
  `rise_ms`, how long getting up takes before it walks (its model's SleeptoStand clip);
  `walk_m`, how far from its spawn it may walk, `[min, max]` metres (0: it stays where it
  is); `settle_ms`, how long it stands after a walk or a fight before it lies down. A
  creature without an entry does not rest. Read once.
  """

  @file_name "creature_rest_cycles.json"

  @type entry :: %{
          emote_id: pos_integer(),
          stand_state: non_neg_integer(),
          rest_ms: {pos_integer(), pos_integer()},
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

  defp entry(%{"emote_id" => emote, "rest_ms" => [rest_min, rest_max]} = row)
       when is_integer(emote) and emote > 0 and is_integer(rest_min) and is_integer(rest_max) and
              rest_min > 0 and rest_max >= rest_min do
    [walk_min, walk_max] = Map.get(row, "walk_m", [0, 0])

    %{
      emote_id: emote,
      stand_state: Map.get(row, "stand_state", 2),
      rest_ms: {rest_min, rest_max},
      rise_ms: Map.get(row, "rise_ms", 0),
      walk_m: {walk_min, walk_max},
      settle_ms: Map.get(row, "settle_ms", 0)
    }
  end

  defp entry(_row), do: nil
end
