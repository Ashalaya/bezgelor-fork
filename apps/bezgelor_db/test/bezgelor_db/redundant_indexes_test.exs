defmodule BezgelorDb.RedundantIndexesTest do
  @moduledoc """
  The busiest per-character tables keep no index that another one already serves, and character
  names are indexed the way they are looked up.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Repo

  @tables ~w(inventory_items achievements quests quest_history characters)

  # A plain (not unique, not partial, not expression) index whose columns are the leading columns of
  # another whole-table index of the same table; of two identical ones, the plain one.
  test "no index is a duplicate or the leading columns of another" do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT a.indexrelid::regclass::text, b.indexrelid::regclass::text
        FROM pg_index a JOIN pg_index b ON a.indrelid = b.indrelid AND a.indexrelid <> b.indexrelid
        WHERE a.indrelid::regclass::text = ANY($1)
          AND NOT a.indisunique AND a.indpred IS NULL AND b.indpred IS NULL
          AND a.indexprs IS NULL AND b.indexprs IS NULL
          AND position(a.indkey::text || ' ' IN b.indkey::text || ' ') = 1
        ORDER BY 1, 2
        """,
        [@tables]
      )

    assert rows == []
  end

  # The lookups compare `lower(name)` among the characters not deleted (`Characters.name_taken?/1`).
  test "live character names are indexed in lower case" do
    %{rows: rows} =
      Repo.query!("SELECT indexdef FROM pg_indexes WHERE tablename = 'characters' AND indexname = 'characters_lower_name_index'")

    assert [[definition]] = rows
    assert definition =~ "lower((name)::text)"
    assert definition =~ "WHERE (deleted_at IS NULL)"
  end
end
