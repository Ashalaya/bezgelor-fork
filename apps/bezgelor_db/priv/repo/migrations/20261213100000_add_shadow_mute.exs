defmodule BezgelorDb.Repo.Migrations.AddShadowMute do
  use Ecto.Migration

  # A shadow mute is a chat mute with mode "shadow": the player's lines look sent and reach nobody.
  # chat_logs.shadowed marks the lines it swallowed; character_mail.held_mute_id marks mail it
  # held back (no foreign key: held mail must stay held even if the mute row were ever removed).
  def change do
    alter table(:chat_mutes) do
      add(:mode, :string, null: false, default: "normal")
    end

    alter table(:chat_logs) do
      add(:shadowed, :boolean, null: false, default: false)
    end

    alter table(:character_mail) do
      add(:held_mute_id, :bigint)
    end

    create(index(:character_mail, [:held_mute_id], where: "held_mute_id IS NOT NULL"))
  end
end
