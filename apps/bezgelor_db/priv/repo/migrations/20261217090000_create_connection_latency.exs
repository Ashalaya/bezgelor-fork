defmodule BezgelorDb.Repo.Migrations.CreateConnectionLatency do
  use Ecto.Migration

  # The round trips a character's connection reported (#2498): one row per character
  # session, written when it leaves the world (BezgelorProtocol.Latency.Flush). A new table
  # only, so it is safe on a running server, and rolling back drops it. The address is kept
  # as its network prefix only, never whole; a character deleted with its account leaves its
  # row (nilify), and the row goes with the account (the account is what played it).
  def change do
    create table(:connection_latency) do
      add(:account_id, references(:accounts, on_delete: :delete_all), null: false)
      add(:character_id, references(:characters, on_delete: :nilify_all))
      add(:started_at, :utc_datetime, null: false)
      add(:ended_at, :utc_datetime, null: false)
      add(:samples, :integer, null: false)
      add(:p50, :integer, null: false)
      add(:p95, :integer, null: false)
      add(:max, :integer, null: false)
      add(:ip_prefix, :string)

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create(index(:connection_latency, [:character_id]))
    create(index(:connection_latency, [:started_at]))
  end
end
