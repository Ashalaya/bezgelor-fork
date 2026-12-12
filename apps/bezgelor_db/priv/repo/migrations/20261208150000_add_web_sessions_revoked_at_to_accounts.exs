defmodule BezgelorDb.Repo.Migrations.AddWebSessionsRevokedAtToAccounts do
  use Ecto.Migration

  # When the account's password was last reset from the website: website sessions and
  # half-finished sign-ins made before it no longer work. Empty for every account until then.
  def change do
    alter table(:accounts) do
      add(:web_sessions_revoked_at, :utc_datetime_usec)
    end
  end
end
