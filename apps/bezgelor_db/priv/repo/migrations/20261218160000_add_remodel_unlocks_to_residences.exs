defmodule BezgelorDb.Repo.Migrations.AddRemodelUnlocksToResidences do
  use Ecto.Migration

  # The remodel options a residence has bought, so it can switch back to one
  # without paying again: HousingWallpaperInfo ids (exterior walls, sky, music,
  # ground, interior wallpaper) and HousingDecorInfo ids (roof, entryway, door).
  def change do
    alter table(:residences) do
      add(:unlocked_wallpapers, {:array, :integer}, null: false, default: [])
      add(:unlocked_decor, {:array, :integer}, null: false, default: [])
    end
  end
end
