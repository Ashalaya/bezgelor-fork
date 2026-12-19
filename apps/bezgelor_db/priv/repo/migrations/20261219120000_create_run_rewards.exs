defmodule BezgelorDb.Repo.Migrations.CreateRunRewards do
  use Ecto.Migration

  # What a public event's run paid a character (`BezgelorWorld.PublicEvent.Run`): the steps paid
  # today, so a relog or a second run does not pay them again. One row per character, holding the
  # day the steps were paid for (`paid_on`, the quest day's date) and the step ids paid that day.
  # The next day overwrites the row. Rolling back drops the table.
  def change do
    create table(:run_rewards, primary_key: false) do
      add(:character_id, references(:characters, on_delete: :delete_all),
        null: false,
        primary_key: true
      )

      add(:paid_on, :date, null: false)
      add(:steps, {:array, :integer}, null: false, default: [])

      timestamps(type: :utc_datetime, updated_at: false)
    end
  end
end
