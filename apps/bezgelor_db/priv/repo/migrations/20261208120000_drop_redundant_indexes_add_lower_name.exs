defmodule BezgelorDb.Repo.Migrations.DropRedundantIndexesAddLowerName do
  @moduledoc """
  Drops indexes that another index already serves (one exact duplicate, five that are the leading
  column of another), which every insert and many updates of the busiest tables had to maintain,
  and adds one for the name lookups, which filter on `lower(name)`.

  Safe on a live database: every index is dropped or built CONCURRENTLY, so reads and writes go on.
  That needs the migration outside a transaction; each statement can be run again if it stops
  half way. Rolling back builds the dropped indexes again.
  """
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  # {index, table, columns}: each is served by the index named in the comment.
  @redundant [
    # inventory_items_location_index (the unique index on the same four columns)
    {:inventory_items_location_idx, :inventory_items, [:character_id, :container_type, :bag_index, :slot]},
    # inventory_items_location_index
    {:inventory_items_character_id_index, :inventory_items, [:character_id]},
    # achievements_character_id_achievement_id_index
    {:achievements_character_id_index, :achievements, [:character_id]},
    # quests_character_id_quest_id_index
    {:quests_character_id_index, :quests, [:character_id]},
    # quest_history_character_id_quest_id_index
    {:quest_history_character_id_index, :quest_history, [:character_id]},
    # characters_account_id_realm_id_index, characters_account_deleted_idx
    {:characters_account_id_index, :characters, [:account_id]}
  ]

  @lower_name :characters_lower_name_index

  def up do
    # A concurrent build that failed leaves an invalid index of the name behind: build it anew.
    execute("DROP INDEX CONCURRENTLY IF EXISTS #{@lower_name}")

    create index(:characters, ["lower(name)"],
             name: @lower_name,
             where: "deleted_at IS NULL",
             concurrently: true
           )

    for {name, table, columns} <- @redundant do
      drop_if_exists index(table, columns, name: name, concurrently: true)
    end

    # An expression index has no statistics until the table is analysed.
    execute("ANALYZE characters")
  end

  def down do
    for {name, table, columns} <- @redundant do
      execute("DROP INDEX CONCURRENTLY IF EXISTS #{name}")
      create index(table, columns, name: name, concurrently: true)
    end

    execute("DROP INDEX CONCURRENTLY IF EXISTS #{@lower_name}")
  end
end
