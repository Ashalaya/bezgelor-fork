defmodule BezgelorDb.Repo.Migrations.AddGardenToResidences do
  use Ecto.Migration

  def change do
    alter table(:residences) do
      add :garden, :map
    end
  end
end
