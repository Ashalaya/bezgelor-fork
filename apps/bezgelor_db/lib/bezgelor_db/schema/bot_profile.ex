defmodule BezgelorDb.Schema.BotProfile do
  @moduledoc """
  What makes a character a bot: whose it is (`owner_account_id`), where it comes from (`origin`:
  `fleet`, `companion` or `external`) and the level it was given, if it did not earn it
  (`assigned_level`). The character is on an account of its own (`account_id`), of kind `"bot"`.
  A deleted bot keeps its row with status `deleted`.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  @primary_key false
  schema "bot_profiles" do
    belongs_to(:character, BezgelorDb.Schema.Character, primary_key: true)
    belongs_to(:account, BezgelorDb.Schema.Account)
    belongs_to(:owner, BezgelorDb.Schema.Account, foreign_key: :owner_account_id)
    field(:realm_id, :integer)
    field(:origin, :string, default: "external")
    field(:assigned_level, :integer)
    field(:status, :string, default: "active")

    timestamps(type: :utc_datetime)
  end

  @origins ~w(fleet companion external)

  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(profile, attrs) do
    profile
    |> cast(attrs, [
      :character_id,
      :account_id,
      :owner_account_id,
      :realm_id,
      :origin,
      :assigned_level,
      :status
    ])
    |> validate_required([:character_id, :account_id, :owner_account_id, :realm_id, :origin])
    |> validate_inclusion(:origin, @origins)
    |> validate_number(:assigned_level, greater_than_or_equal_to: 1, less_than_or_equal_to: 50)
    |> foreign_key_constraint(:character_id)
    |> foreign_key_constraint(:account_id)
    |> foreign_key_constraint(:owner_account_id)
  end
end
