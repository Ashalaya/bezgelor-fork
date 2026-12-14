defmodule BezgelorDb.Schema.TestCase do
  @moduledoc """
  One case of a test plan: `key` (the sheet's id, `A24`), our own `title`, a `priority` from 1 (a
  crash, blocked progress or lost saved data) to 4 (text and other harmless changes), who should
  run it (`who`: faction and level), the `steps` and what to expect.

  Each step is a map with `"label"` (what to do, our words), `"commands"` (the typed command lines
  that set it up, without `/c`, run as typed: each behind its own command's permission) and
  `"check"` (what to look at). A step with no commands is done by hand in the game.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  schema "test_cases" do
    belongs_to :plan, BezgelorDb.Schema.TestPlan
    field :key, :string
    field :title, :string
    field :priority, :integer
    field :area, :string
    field :who, :string
    field :steps, {:array, :map}, default: []
    field :expected, :string
    field :position, :integer, default: 0
    has_many :results, BezgelorDb.Schema.TestResult, foreign_key: :case_id
    timestamps(type: :utc_datetime)
  end

  def changeset(test_case, attrs) do
    test_case
    |> cast(attrs, [:plan_id, :key, :title, :priority, :area, :who, :steps, :expected, :position])
    |> validate_required([:plan_id, :key, :title, :priority])
    |> validate_inclusion(:priority, 1..4)
    |> validate_change(:steps, fn :steps, steps ->
      if Enum.all?(steps, &valid_step?/1),
        do: [],
        else: [steps: "each step needs a label and a list of command lines"]
    end)
    |> unique_constraint([:plan_id, :key])
  end

  defp valid_step?(%{"label" => label} = step) when is_binary(label) do
    commands = Map.get(step, "commands", [])
    is_list(commands) and Enum.all?(commands, &is_binary/1)
  end

  defp valid_step?(_), do: false
end
