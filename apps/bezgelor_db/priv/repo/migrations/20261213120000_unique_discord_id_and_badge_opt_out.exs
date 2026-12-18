defmodule BezgelorDb.Repo.Migrations.UniqueDiscordIdAndBadgeOptOut do
  @moduledoc """
  Discord account linking (issue #2048, docs/design/discord-link.md): one account per Discord user,
  and the player's choice to hide the Linked role the community bot gives.

  * `accounts.discord_badge_hidden`, false by default (a constant default: no table rewrite).
  * A unique index on `accounts.discord_id` where it is set, replacing the plain index of
    2025-12-12, which it serves.

  Safe on a live database and on any data: the index is built CONCURRENTLY, so it needs the
  migration outside a transaction, and each statement can be run again if it stops half way.
  Before the index is built, an empty `discord_id` becomes NULL and a Discord id held by more than
  one account is cleared on all of them (no one of them can be told to be the owner; the players
  link again). Nothing wrote these columns before this change, so both are expected to touch no row.
  """
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  @unique :accounts_discord_id_unique_index
  @plain :accounts_discord_id_index

  def up do
    alter table(:accounts) do
      add_if_not_exists :discord_badge_hidden, :boolean, null: false, default: false
    end

    execute("UPDATE accounts SET discord_id = NULL WHERE discord_id = ''")

    execute("""
    UPDATE accounts SET discord_id = NULL, discord_username = NULL, discord_linked_at = NULL
    WHERE discord_id IN (
      SELECT discord_id FROM accounts WHERE discord_id IS NOT NULL
      GROUP BY discord_id HAVING count(*) > 1
    )
    """)

    # A concurrent build that failed leaves an invalid index of the name behind: build it anew.
    execute("DROP INDEX CONCURRENTLY IF EXISTS #{@unique}")

    create unique_index(:accounts, [:discord_id],
             name: @unique,
             where: "discord_id IS NOT NULL",
             concurrently: true
           )

    drop_if_exists index(:accounts, [:discord_id], name: @plain, concurrently: true)
  end

  def down do
    execute("DROP INDEX CONCURRENTLY IF EXISTS #{@plain}")
    create index(:accounts, [:discord_id], name: @plain, concurrently: true)
    execute("DROP INDEX CONCURRENTLY IF EXISTS #{@unique}")

    alter table(:accounts) do
      remove_if_exists :discord_badge_hidden, :boolean
    end
  end
end
