defmodule BezgelorDb.Schema.TestResult do
  @moduledoc """
  A result a tester reported for a test case: `verdict` `pass`, `fail` or `comment`, a note, the
  build it ran on, whether the reporter is the owner (holds `testing.decide`), the bug report a
  fail filed (`bug_report_id`) and the context captured with it (position, quest state).
  """
  use Ecto.Schema
  import Ecto.Changeset

  @verdicts ~w(pass fail comment)
  @max_note 500

  @type t :: %__MODULE__{}

  schema "test_results" do
    belongs_to :case, BezgelorDb.Schema.TestCase
    field :account_id, :integer
    field :character_id, :integer
    field :verdict, :string
    field :note, :string
    field :build, :string
    field :owner, :boolean, default: false
    belongs_to :bug_report, BezgelorDb.Schema.BugReport
    field :context, :map, default: %{}
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @doc "The verdicts a tester can report."
  def verdicts, do: @verdicts

  @doc "The longest note."
  def max_note, do: @max_note

  def changeset(result, attrs) do
    result
    |> cast(attrs, [
      :case_id,
      :account_id,
      :character_id,
      :verdict,
      :note,
      :build,
      :owner,
      :bug_report_id,
      :context
    ])
    |> validate_required([:case_id, :account_id, :verdict])
    |> validate_inclusion(:verdict, @verdicts)
    |> validate_length(:note, max: @max_note)
    |> validate_note()
  end

  # A comment says something.
  defp validate_note(changeset) do
    note = get_field(changeset, :note)

    if get_field(changeset, :verdict) == "comment" and (note == nil or String.trim(note) == ""),
      do: add_error(changeset, :note, "a comment needs words"),
      else: changeset
  end
end
