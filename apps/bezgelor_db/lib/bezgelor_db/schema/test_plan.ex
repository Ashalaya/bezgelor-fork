defmodule BezgelorDb.Schema.TestPlan do
  @moduledoc """
  A test plan: the cases testers work through for one release (`key`, e.g. `"1.1.4-r1"`). One plan
  is `active` at a time; the Field Kit lists its cases (`BezgelorDb.TestPlans`).
  """
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  schema "test_plans" do
    field :key, :string
    field :title, :string
    field :active, :boolean, default: false
    has_many :cases, BezgelorDb.Schema.TestCase, foreign_key: :plan_id
    timestamps(type: :utc_datetime)
  end

  def changeset(plan, attrs) do
    plan
    |> cast(attrs, [:key, :title, :active])
    |> validate_required([:key, :title])
    |> unique_constraint(:key)
  end
end
