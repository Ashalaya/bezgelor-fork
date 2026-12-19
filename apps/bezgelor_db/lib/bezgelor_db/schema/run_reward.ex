defmodule BezgelorDb.Schema.RunReward do
  @moduledoc """
  The steps a public event's run has paid a character for on `paid_on` (the quest day's date);
  `steps` are the objective ids paid that day (`BezgelorDb.RunRewards`).
  """
  use Ecto.Schema

  @primary_key false

  @type t :: %__MODULE__{}

  schema "run_rewards" do
    field(:character_id, :integer, primary_key: true)
    field(:paid_on, :date)
    field(:steps, {:array, :integer}, default: [])

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
