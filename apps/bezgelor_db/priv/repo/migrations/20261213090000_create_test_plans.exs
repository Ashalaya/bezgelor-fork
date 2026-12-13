defmodule BezgelorDb.Repo.Migrations.CreateTestPlans do
  use Ecto.Migration

  # The test plan testers work through in the Field Kit (docs/design/field-kit-testing.md): a plan
  # per release, its cases with a priority and setup steps (typed command lines), and every
  # result a tester reported. Whether a case is settled is computed from its results
  # (BezgelorDb.TestPlans.Quorum), never stored.
  def change do
    create table(:test_plans) do
      add(:key, :string, null: false)
      add(:title, :string, null: false)
      add(:active, :boolean, null: false, default: false)
      timestamps(type: :utc_datetime)
    end

    create(unique_index(:test_plans, [:key]))

    create table(:test_cases) do
      add(:plan_id, references(:test_plans, on_delete: :delete_all), null: false)
      add(:key, :string, null: false)
      add(:title, :string, null: false)
      add(:priority, :integer, null: false)
      add(:area, :string)
      add(:who, :string)
      add(:steps, {:array, :map}, null: false, default: [])
      add(:expected, :text)
      add(:position, :integer, null: false, default: 0)
      timestamps(type: :utc_datetime)
    end

    create(unique_index(:test_cases, [:plan_id, :key]))
    create(constraint(:test_cases, :priority_range, check: "priority BETWEEN 1 AND 4"))

    create table(:test_results) do
      add(:case_id, references(:test_cases, on_delete: :delete_all), null: false)
      add(:account_id, :integer, null: false)
      add(:character_id, :integer)
      add(:verdict, :string, null: false)
      add(:note, :text)
      add(:build, :string)
      add(:owner, :boolean, null: false, default: false)
      add(:bug_report_id, references(:bug_reports, on_delete: :nilify_all))
      add(:context, :map, null: false, default: %{})
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create(index(:test_results, [:case_id]))
    create(index(:test_results, [:account_id]))
  end
end
