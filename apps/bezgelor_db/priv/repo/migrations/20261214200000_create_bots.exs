defmodule BezgelorDb.Repo.Migrations.CreateBots do
  use Ecto.Migration

  # Player bots (docs/plans/2026-12-14-player-bots-spec.md, section 14). A bot is an ordinary
  # character on an account of its own, of kind 'bot'. The two-column references tie a profile to a
  # character on that account and the account to its kind: the database refuses a profile for a
  # person's character, and refuses to change the kind of an account that has one.
  def change do
    alter table(:accounts) do
      add(:kind, :string, null: false, default: "human")
    end

    create(constraint(:accounts, :accounts_kind, check: "kind IN ('human', 'bot')"))
    create(unique_index(:accounts, [:id, :kind]))
    create(unique_index(:characters, [:id, :account_id]))

    create table(:bot_profiles, primary_key: false) do
      add(
        :character_id,
        references(:characters,
          with: [account_id: :account_id],
          on_delete: :delete_all
        ),
        primary_key: true
      )

      add(
        :account_id,
        references(:accounts, with: [account_kind: :kind], on_delete: :delete_all),
        null: false
      )

      add(:account_kind, :string, null: false, default: "bot")
      add(:realm_id, :integer, null: false)
      # Whose bot it is: the player who runs it, or the operator's account for the server's own.
      add(:owner_account_id, references(:accounts, on_delete: :restrict), null: false)
      add(:origin, :string, null: false, default: "external")
      add(:assigned_level, :integer)
      add(:status, :string, null: false, default: "active")
      timestamps(type: :utc_datetime)
    end

    create(constraint(:bot_profiles, :bot_profiles_kind, check: "account_kind = 'bot'"))

    create(
      constraint(:bot_profiles, :bot_profiles_origin,
        check: "origin IN ('fleet', 'companion', 'external')"
      )
    )

    create(
      constraint(:bot_profiles, :bot_profiles_status, check: "status IN ('active', 'deleted')")
    )

    create(unique_index(:bot_profiles, [:account_id]))
    create(index(:bot_profiles, [:owner_account_id, :realm_id]))

    # Names bots have or had. Never freed: a person cannot take one, also after the bot is gone.
    create table(:bot_names, primary_key: false) do
      # The name in lower case, as names are compared.
      add(:name, :string, primary_key: true)
      add(:shown, :string, null: false)
      add(:race, :integer)
      add(:character_id, references(:characters, on_delete: :nilify_all))
      add(:reserved_at, :utc_datetime, null: false)
    end

    # A bot program's token. Only the hash is stored; what it may do comes from the account's roles.
    create table(:bot_link_tokens) do
      add(:account_id, references(:accounts, on_delete: :delete_all), null: false)
      add(:realm_id, :integer, null: false)
      add(:name, :string, null: false)
      add(:token_hash, :binary, null: false)
      add(:last_used_at, :utc_datetime)
      add(:expires_at, :utc_datetime, null: false)
      add(:revoked_at, :utc_datetime)
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create(unique_index(:bot_link_tokens, [:token_hash]))
    create(index(:bot_link_tokens, [:account_id]))
  end
end
