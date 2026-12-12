defmodule BezgelorDb.Repo.Migrations.CreatePlayerIdeas do
  use Ecto.Migration

  # Suggestions players send with `/c idea` (docs/design/player-commands.md), apart from bug
  # reports. A new table only: nothing existing is altered or rewritten, so it is safe on a running
  # server, and rolling back drops it. Account and character ids carry no foreign key, as in
  # bug_reports: the idea outlives a deleted character.
  def change do
    create table(:player_ideas) do
      add :realm_id, :integer, null: false
      add :account_id, :integer, null: false
      add :character_id, :integer
      add :character_name, :string
      add :text, :text, null: false
      add :world_id, :integer
      add :zone_id, :integer
      add :server_build, :string
      # new, considering, planned, done, declined
      add :status, :string, null: false, default: "new"

      timestamps(type: :utc_datetime_usec)
    end

    create index(:player_ideas, [:account_id, :inserted_at])
    create index(:player_ideas, [:status, :inserted_at])
    create index(:player_ideas, [:inserted_at])
  end
end
